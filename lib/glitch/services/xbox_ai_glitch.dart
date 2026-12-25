import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/services/atomic_json_glitch.dart';
import 'package:mangayomi/utils/log/logger.dart';
import 'package:path_provider/path_provider.dart';

/// Settings of the Xbox local AI server (xllama, OpenAI-compatible) that
/// re-ranks subtitle search candidates with its embedding and rerank models.
class XboxAiSettingsGlitch {
  const XboxAiSettingsGlitch({
    this.enabled = false,
    this.baseUrl = defaultBaseUrl,
    this.rerankModel = defaultRerankModel,
    this.embedModel = defaultEmbedModel,
  });

  static const defaultBaseUrl = 'http://192.168.0.7:11434/v1';
  static const defaultRerankModel = 'rerank-bge-v2-m3';
  static const defaultEmbedModel = 'embed-bge-m3';
  static const fileName = 'glitch_xbox_ai.json';

  final bool enabled;
  final String baseUrl;
  final String rerankModel;
  final String embedModel;

  static String _text(Object? value, String fallback) {
    if (value is String && value.trim().isNotEmpty) return value.trim();
    return fallback;
  }

  factory XboxAiSettingsGlitch.fromJson(Map<String, dynamic> json) =>
      XboxAiSettingsGlitch(
        enabled: json['enabled'] == true,
        baseUrl: _text(json['base_url'], defaultBaseUrl),
        rerankModel: _text(json['rerank_model'], defaultRerankModel),
        embedModel: _text(json['embed_model'], defaultEmbedModel),
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'base_url': baseUrl,
    'rerank_model': rerankModel,
    'embed_model': embedModel,
  };

  XboxAiSettingsGlitch copyWith({
    bool? enabled,
    String? baseUrl,
    String? rerankModel,
    String? embedModel,
  }) => XboxAiSettingsGlitch(
    enabled: enabled ?? this.enabled,
    baseUrl: baseUrl ?? this.baseUrl,
    rerankModel: rerankModel ?? this.rerankModel,
    embedModel: embedModel ?? this.embedModel,
  );

  @override
  bool operator ==(Object other) =>
      other is XboxAiSettingsGlitch &&
      other.enabled == enabled &&
      other.baseUrl == baseUrl &&
      other.rerankModel == rerankModel &&
      other.embedModel == embedModel;

  @override
  int get hashCode => Object.hash(enabled, baseUrl, rerankModel, embedModel);
}

class XboxAiSettingsStoreGlitch {
  XboxAiSettingsStoreGlitch(this.directory);

  final Future<Directory> Function() directory;

  Future<File> _file() async => File(
    '${(await directory()).path}${Platform.pathSeparator}'
    '${XboxAiSettingsGlitch.fileName}',
  );

  Future<XboxAiSettingsGlitch> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return const XboxAiSettingsGlitch();
      final json = jsonDecode(await file.readAsString());
      if (json is! Map) return const XboxAiSettingsGlitch();
      return XboxAiSettingsGlitch.fromJson(Map<String, dynamic>.from(json));
    } catch (error) {
      AppLogger.log(
        'Xbox AI: could not read settings, using defaults: $error',
        logLevel: LogLevel.warning,
      );
      return const XboxAiSettingsGlitch();
    }
  }

  Future<void> save(XboxAiSettingsGlitch settings) async {
    await writeJsonFileGlitch(await _file(), settings.toJson());
  }
}

class XboxAiSettingsNotifierGlitch extends Notifier<XboxAiSettingsGlitch> {
  XboxAiSettingsNotifierGlitch([XboxAiSettingsStoreGlitch? store])
    : _store =
          store ?? XboxAiSettingsStoreGlitch(getApplicationSupportDirectory);

  final XboxAiSettingsStoreGlitch _store;
  Future<void>? _loaded;
  Future<void> _writes = Future<void>.value();

  @override
  XboxAiSettingsGlitch build() {
    _loaded = _store.load().then((settings) {
      if (ref.mounted) state = settings;
    });
    return const XboxAiSettingsGlitch();
  }

  Future<void> get ready => _loaded ?? Future<void>.value();

  Future<void> update(
    XboxAiSettingsGlitch Function(XboxAiSettingsGlitch) change,
  ) async {
    final result = _writes.catchError((_) {}).then((_) async {
      await ready;
      final next = change(state);
      await _store.save(next);
      if (ref.mounted) state = next;
    });
    _writes = result;
    await result;
  }

  Future<void> setEnabled(bool value) =>
      update((s) => s.copyWith(enabled: value));
  Future<void> setBaseUrl(String value) =>
      update((s) => s.copyWith(baseUrl: value));
  Future<void> setRerankModel(String value) =>
      update((s) => s.copyWith(rerankModel: value));
  Future<void> setEmbedModel(String value) =>
      update((s) => s.copyWith(embedModel: value));
}

final xboxAiSettingsProviderGlitch =
    NotifierProvider<XboxAiSettingsNotifierGlitch, XboxAiSettingsGlitch>(
      XboxAiSettingsNotifierGlitch.new,
    );

/// Reads the saved settings straight from disk (subtitle search runs outside
/// the settings screen and must not depend on when the provider loaded).
Future<XboxAiSettingsGlitch> readXboxAiSettingsGlitch() =>
    XboxAiSettingsStoreGlitch(getApplicationSupportDirectory).load();

class XboxAiException implements Exception {
  const XboxAiException(this.message);
  final String message;

  @override
  String toString() => 'XboxAiException: $message';
}

class XboxAiProbeGlitch {
  const XboxAiProbeGlitch({required this.milliseconds, required this.scores});
  final int milliseconds;
  final List<double> scores;
}

/// Talks to xllama's OpenAI-compatible `/embeddings` and `/rerank` endpoints.
class XboxAiClientGlitch {
  XboxAiClientGlitch({
    required String baseUrl,
    this.rerankModel = XboxAiSettingsGlitch.defaultRerankModel,
    this.embedModel = XboxAiSettingsGlitch.defaultEmbedModel,
    this.timeout = const Duration(seconds: 30),
    HttpClient Function()? clients,
  }) : baseUrl = normalizeXboxAiBaseUrlGlitch(baseUrl),
       _clients = clients ?? _defaultClient;

  factory XboxAiClientGlitch.fromSettings(XboxAiSettingsGlitch settings) =>
      XboxAiClientGlitch(
        baseUrl: settings.baseUrl,
        rerankModel: settings.rerankModel,
        embedModel: settings.embedModel,
      );

  static HttpClient _defaultClient() =>
      HttpClient()..connectionTimeout = const Duration(seconds: 8);

  /// xllama accepts `http://host:port/v1` with or without the trailing slash,
  /// and people often paste just `host:port`; keep the path the user chose
  /// (some put the server under a prefix) and only fix a missing scheme.
  static String normalizeXboxAiBaseUrlGlitch(String input) {
    var text = input.trim();
    if (text.isEmpty) return XboxAiSettingsGlitch.defaultBaseUrl;
    if (!text.contains('://')) text = 'http://$text';
    return text.replaceFirst(RegExp(r'/+$'), '');
  }

  final String baseUrl;
  final String rerankModel;
  final String embedModel;
  final Duration timeout;
  final HttpClient Function() _clients;

  Uri endpointGlitch(String path) => Uri.parse('$baseUrl/$path');

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, Object?> body,
  ) async {
    final client = _clients();
    try {
      final request = await client
          .postUrl(endpointGlitch(path))
          .timeout(timeout);
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
      final response = await request.close().timeout(timeout);
      final text = await response
          .transform(utf8.decoder)
          .join()
          .timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw XboxAiException('HTTP ${response.statusCode}');
      }
      final decoded = jsonDecode(text);
      if (decoded is! Map) throw const FormatException('not a JSON object');
      return Map<String, dynamic>.from(decoded);
    } on XboxAiException {
      rethrow;
    } catch (error) {
      throw XboxAiException('$error');
    } finally {
      client.close(force: true);
    }
  }

  /// Relevance score of every document for [query], aligned to [documents].
  Future<List<double>> rerankScores(
    String query,
    List<String> documents,
  ) async {
    if (documents.isEmpty) return const [];
    final json = await _postJson('rerank', {
      'model': rerankModel,
      'query': query,
      'documents': documents,
    });
    final results = json['results'];
    if (results is! List) {
      throw const XboxAiException('rerank response has no results');
    }
    final scores = List<double>.filled(
      documents.length,
      double.negativeInfinity,
    );
    var seen = 0;
    for (final item in results) {
      if (item is! Map) continue;
      final index = item['index'];
      final score = item['relevance_score'];
      if (index is! num || score is! num) continue;
      final i = index.toInt();
      if (i < 0 || i >= scores.length) continue;
      scores[i] = score.toDouble();
      seen++;
    }
    if (seen == 0) throw const XboxAiException('rerank response is empty');
    return scores;
  }

  /// One embedding vector per input, in input order. Inputs are sent in
  /// batches (up to [_embedBatchSizeGlitch] per request) so a list of
  /// candidate titles still costs one Xbox round trip.
  Future<List<List<double>>> embedTexts(List<String> inputs) async {
    if (inputs.isEmpty) return const [];
    final vectors = <List<double>>[];
    for (var start = 0; start < inputs.length; start += _embedBatchSizeGlitch) {
      final batch = inputs.sublist(
        start,
        start + _embedBatchSizeGlitch > inputs.length
            ? inputs.length
            : start + _embedBatchSizeGlitch,
      );
      vectors.addAll(await _embedBatch(batch));
    }
    return vectors;
  }

  static const _embedBatchSizeGlitch = 32;

  Future<List<List<double>>> _embedBatch(List<String> inputs) async {
    final json = await _postJson('embeddings', {
      'model': embedModel,
      'input': inputs,
    });
    final data = json['data'];
    if (data is! List) {
      throw const XboxAiException('embeddings response has no data');
    }
    final vectors = List<List<double>?>.filled(inputs.length, null);
    for (var k = 0; k < data.length; k++) {
      final item = data[k];
      if (item is! Map) continue;
      final index = item['index'] is num ? (item['index'] as num).toInt() : k;
      final embedding = item['embedding'];
      if (index < 0 || index >= vectors.length || embedding is! List) continue;
      vectors[index] = [
        for (final value in embedding)
          if (value is num) value.toDouble(),
      ];
    }
    if (vectors.any((v) => v == null || v.isEmpty)) {
      throw const XboxAiException('embeddings response is incomplete');
    }
    return vectors.cast<List<double>>();
  }

  /// Short round trip the settings screen shows: rerank two sample titles.
  Future<XboxAiProbeGlitch> probe() async {
    final watch = Stopwatch()..start();
    final scores = await rerankScores('장송의 프리렐', const [
      'Frieren: Beyond Journey\'s End',
      '다른 애니메이션',
    ]);
    watch.stop();
    return XboxAiProbeGlitch(
      milliseconds: watch.elapsedMilliseconds,
      scores: scores,
    );
  }
}

/// Disk cache of bge-m3 embeddings keyed by model and exact input text.
/// Subtitle searches see the same Anissia/AniList/OpenSubtitles candidates
/// again and again; keeping their vectors means a repeated search only embeds
/// what is new, and all new candidate titles go in one batched request.
class XboxAiEmbeddingCacheGlitch {
  XboxAiEmbeddingCacheGlitch({
    Future<Directory> Function()? directory,
    this.maxEntries = 512,
  }) : _directory = directory ?? getApplicationSupportDirectory;

  static const fileName = 'glitch_xbox_ai_embeddings.json';
  static const _version = 1;

  final Future<Directory> Function() _directory;
  final int maxEntries;
  final Map<String, List<double>> _entries = {};
  Future<void>? _loaded;
  Future<void> _writes = Future<void>.value();

  static String _key(String model, String text) => '$model\u0000$text';

  Future<void> ready() => _loaded ??= _read();

  Future<void> _read() async {
    try {
      final directory = await _directory();
      final file = File('${directory.path}${Platform.pathSeparator}$fileName');
      if (!await file.exists()) return;
      final json = jsonDecode(await file.readAsString());
      if (json is! Map || json['entries'] is! Map) return;
      final entries = json['entries'] as Map;
      for (final entry in entries.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is! String || value is! List) continue;
        final vector = <double>[
          for (final item in value)
            if (item is num) item.toDouble(),
        ];
        if (vector.isNotEmpty) _entries[key] = vector;
      }
      _trim();
    } catch (error) {
      // A missing or corrupt cache must never break subtitle search.
      AppLogger.log(
        'Xbox AI embedding cache read failed: $error',
        logLevel: LogLevel.warning,
      );
    }
  }

  Future<List<double>?> get(String model, String text) async {
    await ready();
    return _entries[_key(model, text)];
  }

  Future<void> putAll(
    String model,
    List<String> texts,
    List<List<double>> vectors,
  ) async {
    await ready();
    final count = texts.length < vectors.length ? texts.length : vectors.length;
    for (var i = 0; i < count; i++) {
      final key = _key(model, texts[i]);
      _entries.remove(key);
      _entries[key] = vectors[i];
    }
    _trim();
  }

  void _trim() {
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  /// Writes the cache once; failures are logged and swallowed, the vectors
  /// stay usable in memory for this session.
  Future<void> flush() {
    final write = _writes.catchError((_) {}).then((_) async {
      try {
        final directory = await _directory();
        final file = File(
          '${directory.path}${Platform.pathSeparator}$fileName',
        );
        await writeJsonFileGlitch(file, {
          'version': _version,
          'entries': _entries,
        });
      } catch (error) {
        AppLogger.log(
          'Xbox AI embedding cache write failed: $error',
          logLevel: LogLevel.warning,
        );
      }
    });
    _writes = write;
    return write;
  }
}

XboxAiEmbeddingCacheGlitch? _defaultEmbeddingCacheGlitch;

XboxAiEmbeddingCacheGlitch get defaultXboxAiEmbeddingCacheGlitch =>
    _defaultEmbeddingCacheGlitch ??= XboxAiEmbeddingCacheGlitch();

Future<List<List<double>>> _embedWithCacheGlitch(
  XboxAiClientGlitch client,
  String model,
  List<String> texts,
  XboxAiEmbeddingCacheGlitch cache,
) async {
  final vectors = List<List<double>?>.filled(texts.length, null);
  final missing = <String>[];
  final positions = <String, List<int>>{};
  for (var i = 0; i < texts.length; i++) {
    final cached = await cache.get(model, texts[i]);
    if (cached != null) {
      vectors[i] = cached;
      continue;
    }
    if (positions.putIfAbsent(texts[i], () => <int>[]).isEmpty) {
      missing.add(texts[i]);
    }
    positions[texts[i]]!.add(i);
  }
  if (missing.isNotEmpty) {
    final fresh = await client.embedTexts(missing);
    for (var j = 0; j < missing.length; j++) {
      for (final i in positions[missing[j]]!) {
        vectors[i] = fresh[j];
      }
    }
    await cache.putAll(model, missing, fresh);
    await cache.flush();
  }
  if (vectors.any((v) => v == null || v.isEmpty)) {
    throw const XboxAiException('embeddings response is incomplete');
  }
  return vectors.cast<List<double>>();
}

/// Indices of [scores] from the highest score down (ties keep input order).
List<int> rankedByScoreGlitch(List<double> scores) {
  final indices = List<int>.generate(scores.length, (i) => i);
  indices.sort((a, b) {
    final byScore = scores[b].compareTo(scores[a]);
    return byScore != 0 ? byScore : a.compareTo(b);
  });
  return indices;
}

double cosineSimilarityGlitch(List<double> a, List<double> b) {
  if (a.isEmpty || a.length != b.length) return 0;
  var dot = 0.0, na = 0.0, nb = 0.0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    na += a[i] * a[i];
    nb += b[i] * b[i];
  }
  if (na == 0 || nb == 0) return 0;
  return dot / math.sqrt(na * nb);
}

/// Ranks [documents] against [query] with the Xbox AI server.
///
/// 1. Embed query + documents (batched, kept in the embedding cache) and take
///    the closest [rerankTopK] by cosine similarity — this is also what makes
///    Korean titles match English/Japanese release names.
/// 2. Rerank only that shortlist with the rerank model, so a big candidate
///    list still costs one rerank request and a rerank timeout cannot undo
///    the embedding order.
///
/// When embeddings fail the whole list is sent to the rerank model; when the
/// rerank model fails the embedding order is returned. Null means both failed
/// (or the feature is off) and callers keep the provider's original order.
Future<List<int>?> xboxRankTextsGlitch(
  XboxAiSettingsGlitch settings,
  String query,
  List<String> documents, {
  XboxAiEmbeddingCacheGlitch? cache,
  int rerankTopK = 8,
}) async {
  if (!settings.enabled || documents.isEmpty) return null;
  final client = XboxAiClientGlitch.fromSettings(settings);
  final store = cache ?? defaultXboxAiEmbeddingCacheGlitch;

  List<int>? embeddingOrder;
  try {
    final vectors = await _embedWithCacheGlitch(client, settings.embedModel, [
      query,
      ...documents,
    ], store);
    final scores = [
      for (var i = 1; i < vectors.length; i++)
        cosineSimilarityGlitch(vectors.first, vectors[i]),
    ];
    embeddingOrder = rankedByScoreGlitch(scores);
  } catch (error) {
    AppLogger.log(
      'Xbox AI embeddings failed: $error',
      logLevel: LogLevel.warning,
    );
  }

  final limit = rerankTopK <= 0
      ? documents.length
      : math.min(rerankTopK, documents.length);
  final shortlist = embeddingOrder == null
      ? [for (var i = 0; i < documents.length; i++) i]
      : embeddingOrder.take(limit).toList();
  try {
    final scores = await client.rerankScores(query, [
      for (final i in shortlist) documents[i],
    ]);
    final ranked = rankedByScoreGlitch(scores);
    final order = [for (final k in ranked) shortlist[k]];
    if (embeddingOrder != null) {
      final picked = order.toSet();
      order.addAll(embeddingOrder.where((i) => !picked.contains(i)));
    }
    return order;
  } catch (error) {
    AppLogger.log(
      embeddingOrder == null
          ? 'Xbox AI rerank failed: $error'
          : 'Xbox AI rerank failed, keeping embedding order: $error',
      logLevel: LogLevel.warning,
    );
    return embeddingOrder;
  }
}
