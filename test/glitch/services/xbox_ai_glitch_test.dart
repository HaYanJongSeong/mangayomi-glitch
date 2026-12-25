import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/xbox_ai_glitch.dart';

void main() {
  test('base URL: scheme is added, trailing slashes dropped, path kept', () {
    expect(
      XboxAiClientGlitch.normalizeXboxAiBaseUrlGlitch('192.168.0.7:11434/v1'),
      'http://192.168.0.7:11434/v1',
    );
    expect(
      XboxAiClientGlitch.normalizeXboxAiBaseUrlGlitch(
        'http://192.168.0.7:11434/v1//',
      ),
      'http://192.168.0.7:11434/v1',
    );
    expect(
      XboxAiClientGlitch.normalizeXboxAiBaseUrlGlitch('  '),
      XboxAiSettingsGlitch.defaultBaseUrl,
    );
    final client = XboxAiClientGlitch(baseUrl: 'xllama.local/v1');
    expect(
      client.endpointGlitch('rerank').toString(),
      'http://xllama.local/v1/rerank',
    );
  });

  test('settings survive a JSON round trip and fall back on bad values', () {
    const settings = XboxAiSettingsGlitch(
      enabled: true,
      baseUrl: 'http://10.0.0.5:11434/v1',
      rerankModel: 'my-rerank',
      embedModel: 'my-embed',
    );
    expect(XboxAiSettingsGlitch.fromJson(settings.toJson()), settings);
    expect(
      XboxAiSettingsGlitch.fromJson({
        'enabled': 'yes',
        'base_url': '',
        'rerank_model': 3,
      }),
      const XboxAiSettingsGlitch(),
    );
    expect(
      settings.copyWith(enabled: false),
      const XboxAiSettingsGlitch(
        baseUrl: 'http://10.0.0.5:11434/v1',
        rerankModel: 'my-rerank',
        embedModel: 'my-embed',
      ),
    );
  });

  test('store saves and loads the settings file', () async {
    final folder = Directory.systemTemp.createTempSync('xbox-ai-settings');
    addTearDown(() => folder.deleteSync(recursive: true));
    final store = XboxAiSettingsStoreGlitch(() async => folder);
    expect(await store.load(), const XboxAiSettingsGlitch());
    const next = XboxAiSettingsGlitch(
      enabled: true,
      baseUrl: 'http://192.168.0.7:11434/v1',
    );
    await store.save(next);
    expect(await store.load(), next);
    await File(
      '${folder.path}${Platform.pathSeparator}${XboxAiSettingsGlitch.fileName}',
    ).writeAsString('not json');
    expect(await store.load(), const XboxAiSettingsGlitch());
  });

  test(
    'rankedByScoreGlitch orders high scores first and keeps ties stable',
    () {
      expect(rankedByScoreGlitch([1.0, 5.0, 3.0]), [1, 2, 0]);
      expect(rankedByScoreGlitch([2.0, 2.0, 2.0]), [0, 1, 2]);
    },
  );

  test('cosineSimilarityGlitch is 1 for equal vectors', () {
    expect(cosineSimilarityGlitch([1.0, 0.0], [2.0, 0.0]), closeTo(1.0, 1e-9));
    expect(cosineSimilarityGlitch([1.0, 0.0], [0.0, 1.0]), closeTo(0.0, 1e-9));
    expect(cosineSimilarityGlitch([], []), 0);
  });

  group('XboxAiClientGlitch against a local fake xllama', () {
    late HttpServer server;
    late String baseUrl;
    late List<Map<String, dynamic>> seen;

    setUp(() async {
      seen = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://127.0.0.1:${server.port}/v1';
      server.listen((request) async {
        final raw = await utf8.decoder.bind(request).join();
        final body = raw.isEmpty
            ? null
            : jsonDecode(raw) as Map<String, dynamic>;
        seen.add({'path': request.uri.path, 'body': body});
        final response = request.response;
        response.headers.contentType = ContentType.json;
        if (request.uri.path == '/v1/rerank') {
          final query = '${body?['query']}';
          if (query == 'fail') {
            response.statusCode = 500;
            await response.close();
            return;
          }
          final docs = (body!['documents'] as List).cast<String>();
          final results = <Map<String, Object>>[];
          // Reverse the order to prove the client re-aligns by index.
          for (var i = docs.length - 1; i >= 0; i--) {
            final score = docs[i].contains('high')
                ? 7.0
                : docs[i].contains('low')
                ? -3.0
                : 0.5 + i * 0.1;
            results.add({'index': i, 'relevance_score': score});
          }
          response.write(jsonEncode({'model': 'rerank', 'results': results}));
        } else if (request.uri.path == '/v1/embeddings') {
          final inputs = (body!['input'] as List).cast<String>();
          final data = <Map<String, Object>>[];
          for (var i = inputs.length - 1; i >= 0; i--) {
            final embedding = inputs[i].contains('low')
                ? [0.0, 1.0]
                : [1.0, 0.0];
            data.add({'index': i, 'embedding': embedding});
          }
          response.write(jsonEncode({'data': data}));
        } else {
          response.statusCode = 404;
        }
        await response.close();
      });
    });

    tearDown(() => server.close(force: true));

    test('rerankScores aligns scores to the documents order', () async {
      final client = XboxAiClientGlitch(baseUrl: baseUrl);
      final scores = await client.rerankScores('q', [
        'high match',
        'low match',
        'other',
      ]);
      expect(scores, [7.0, -3.0, closeTo(0.7, 1e-9)]);
      expect(seen.single['path'], '/v1/rerank');
      final body = seen.single['body'] as Map<String, dynamic>;
      expect(body['model'], XboxAiSettingsGlitch.defaultRerankModel);
      expect(body['query'], 'q');
      expect(body['documents'], ['high match', 'low match', 'other']);
    });

    test('embedTexts returns vectors in input order', () async {
      final client = XboxAiClientGlitch(baseUrl: baseUrl);
      final vectors = await client.embedTexts(['high', 'low']);
      expect(vectors, [
        [1.0, 0.0],
        [0.0, 1.0],
      ]);
      final body = seen.single['body'] as Map<String, dynamic>;
      expect(body['model'], XboxAiSettingsGlitch.defaultEmbedModel);
    });

    test('an HTTP error becomes XboxAiException', () async {
      final client = XboxAiClientGlitch(baseUrl: baseUrl);
      await expectLater(
        client.rerankScores('fail', ['a']),
        throwsA(isA<XboxAiException>()),
      );
    });

    test('probe returns timing and the sample scores', () async {
      final probe = await XboxAiClientGlitch(baseUrl: baseUrl).probe();
      expect(probe.milliseconds, greaterThanOrEqualTo(0));
      expect(probe.scores.length, 2);
      expect(probe.scores.every((score) => score.isFinite), isTrue);
    });

    test('xboxRankTextsGlitch is off when disabled', () async {
      const settings = XboxAiSettingsGlitch(baseUrl: 'http://127.0.0.1:1/v1');
      expect(await xboxRankTextsGlitch(settings, 'q', ['a']), isNull);
      expect(seen, isEmpty);
    });

    test('xboxRankTextsGlitch ranks by rerank score', () async {
      final folder = Directory.systemTemp.createTempSync('xbox-ai-embed');
      addTearDown(() => folder.deleteSync(recursive: true));
      final cache = XboxAiEmbeddingCacheGlitch(directory: () async => folder);
      final settings = XboxAiSettingsGlitch(enabled: true, baseUrl: baseUrl);
      final order = await xboxRankTextsGlitch(settings, 'q', [
        'low match',
        'high match',
      ], cache: cache);
      expect(order, [1, 0]);
      expect(seen.map((r) => r['path']), ['/v1/embeddings', '/v1/rerank']);
      // The query and both documents go in one batched embedding request.
      final embedBody = seen.first['body'] as Map<String, dynamic>;
      expect(embedBody['input'], ['q', 'low match', 'high match']);
    });

    test(
      'xboxRankTextsGlitch reuses cached embeddings across searches',
      () async {
        final folder = Directory.systemTemp.createTempSync('xbox-ai-embed');
        addTearDown(() => folder.deleteSync(recursive: true));
        final cache = XboxAiEmbeddingCacheGlitch(directory: () async => folder);
        final settings = XboxAiSettingsGlitch(enabled: true, baseUrl: baseUrl);
        expect(
          await xboxRankTextsGlitch(settings, 'q', [
            'low match',
            'high match',
          ], cache: cache),
          [1, 0],
        );
        seen.clear();
        expect(
          await xboxRankTextsGlitch(settings, 'q', [
            'low match',
            'high match',
          ], cache: cache),
          [1, 0],
        );
        // Every vector was cached: only the rerank shortlist is sent now.
        expect(seen.map((r) => r['path']), ['/v1/rerank']);
        final rerankBody = seen.single['body'] as Map<String, dynamic>;
        expect(rerankBody['documents'], ['high match', 'low match']);

        // A fresh cache instance reads the vectors back from disk.
        final reopened = XboxAiEmbeddingCacheGlitch(
          directory: () async => folder,
        );
        expect(await reopened.get('embed-bge-m3', 'high match'), [1.0, 0.0]);
        expect(await reopened.get('embed-bge-m3', 'q'), [1.0, 0.0]);
      },
    );

    test('xboxRankTextsGlitch falls back to embedding cosine', () async {
      final folder = Directory.systemTemp.createTempSync('xbox-ai-embed');
      addTearDown(() => folder.deleteSync(recursive: true));
      final cache = XboxAiEmbeddingCacheGlitch(directory: () async => folder);
      final settings = XboxAiSettingsGlitch(enabled: true, baseUrl: baseUrl);
      final order = await xboxRankTextsGlitch(settings, 'fail', [
        'low match',
        'high match',
      ], cache: cache);
      expect(order, [1, 0]);
      expect(seen.map((r) => r['path']), ['/v1/embeddings', '/v1/rerank']);
    });

    test('xboxRankTextsGlitch reranks only the embedding shortlist', () async {
      final folder = Directory.systemTemp.createTempSync('xbox-ai-embed');
      addTearDown(() => folder.deleteSync(recursive: true));
      final cache = XboxAiEmbeddingCacheGlitch(directory: () async => folder);
      final settings = XboxAiSettingsGlitch(enabled: true, baseUrl: baseUrl);
      final order = await xboxRankTextsGlitch(
        settings,
        'q',
        ['low match', 'a', 'b', 'c', 'high match'],
        cache: cache,
        rerankTopK: 2,
      );
      // The fake embedding server gives every non-'low' text the query vector,
      // so the tie keeps input order: a, b, c, high match come first.
      expect(order, [2, 1, 3, 4, 0]);
      final rerankBody = seen[1]['body'] as Map<String, dynamic>;
      expect((rerankBody['documents'] as List).length, 2);
      expect(rerankBody['documents'], ['a', 'b']);
    });

    test('xboxRankTextsGlitch returns null when the server is down', () async {
      final folder = Directory.systemTemp.createTempSync('xbox-ai-embed');
      addTearDown(() => folder.deleteSync(recursive: true));
      final cache = XboxAiEmbeddingCacheGlitch(directory: () async => folder);
      const settings = XboxAiSettingsGlitch(
        enabled: true,
        baseUrl: 'http://127.0.0.1:1/v1',
      );
      expect(
        await xboxRankTextsGlitch(settings, 'q', ['a', 'b'], cache: cache),
        isNull,
      );
    });

    test(
      'embedding cache survives corrupt files and trims old entries',
      () async {
        final folder = Directory.systemTemp.createTempSync('xbox-ai-embed');
        addTearDown(() => folder.deleteSync(recursive: true));
        await File(
          '${folder.path}${Platform.pathSeparator}'
          '${XboxAiEmbeddingCacheGlitch.fileName}',
        ).writeAsString('not json');
        final cache = XboxAiEmbeddingCacheGlitch(
          directory: () async => folder,
          maxEntries: 2,
        );
        expect(await cache.get('m', 'a'), isNull);
        await cache.putAll(
          'm',
          ['a', 'b', 'c'],
          [
            [1.0],
            [2.0],
            [3.0],
          ],
        );
        await cache.flush();
        expect(await cache.get('m', 'a'), isNull);
        expect(await cache.get('m', 'b'), [2.0]);
        expect(await cache.get('m', 'c'), [3.0]);
      },
    );
  });
}
