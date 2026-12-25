import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/services/xbox_ai_glitch.dart';
import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:mangayomi/glitch/utils/toast_glitch.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// Settings for the Xbox local AI server (xllama) used to re-rank external
/// subtitle search candidates (settings › Glitch › Xbox local AI).
class XboxAiScreenGlitch extends ConsumerStatefulWidget {
  const XboxAiScreenGlitch({super.key});

  @override
  ConsumerState<XboxAiScreenGlitch> createState() => _XboxAiScreenGlitchState();
}

class _XboxAiScreenGlitchState extends ConsumerState<XboxAiScreenGlitch> {
  bool _testing = false;
  String? _probe;

  Future<void> _edit(
    String title,
    String current,
    Future<void> Function(String) save,
  ) async {
    final controller = TextEditingController(text: current);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => ShioriDialog(
        title: title,
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: Text(context.l10n.ok),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || value.trim().isEmpty) return;
    try {
      await save(value.trim());
    } catch (_) {
      if (mounted) toastSaveFailedGlitch(context);
    }
  }

  Future<void> _runProbe(XboxAiSettingsGlitch settings) async {
    setState(() {
      _testing = true;
      _probe = null;
    });
    final ko = context.koGlitch;
    try {
      final probe = await XboxAiClientGlitch.fromSettings(settings).probe();
      final scores = probe.scores.map((s) => s.toStringAsFixed(1)).join(' / ');
      if (mounted) {
        setState(() {
          _probe = ko
              ? '연결됨 · ${probe.milliseconds}ms · 점수 $scores'
              : 'Connected · ${probe.milliseconds}ms · scores $scores';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _probe = ko ? '연결 실패: $error' : 'Failed: $error';
        });
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ko = context.koGlitch;
    final settings = ref.watch(xboxAiSettingsProviderGlitch);
    final notifier = ref.read(xboxAiSettingsProviderGlitch.notifier);
    Future<void> Function() guard(Future<void> Function() write) => () async {
      try {
        await write();
      } catch (_) {
        if (context.mounted) toastSaveFailedGlitch(context);
      }
    };
    return Scaffold(
      appBar: AppBar(title: Text(ko ? 'Xbox 로컬 AI' : 'Xbox local AI')),
      body: ListView(
        padding: pageInsets(context),
        children: [
          ShioriSettingsGroup(
            title: ko ? '자막 검색' : 'Subtitle search',
            children: [
              ShioriSwitchRow(
                title: ko ? '제목·에피소드 재정렬' : 'Re-rank titles and episodes',
                value: settings.enabled,
                onChanged: (value) => guard(() => notifier.setEnabled(value))(),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Text(
                  ko
                      ? '외부 자막 검색 후보를 xllama 임베딩·리랭크 모델로 입력 제목과의 유사도 순으로 정렬합니다. 꺼져 있으면 원래 순서를 씁니다.'
                      : 'Orders external subtitle candidates by similarity to the typed title with the xllama embedding/rerank models. Off: keeps the original order.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
          ShioriSettingsGroup(
            title: ko ? '서버 (xllama)' : 'Server (xllama)',
            children: [
              ShioriSettingRow(
                title: ko ? '서버 주소' : 'Server address',
                icon: Symbols.dns_rounded,
                subtitle: settings.baseUrl,
                enabled: true,
                onTap: () => _edit(
                  ko ? '서버 주소' : 'Server address',
                  settings.baseUrl,
                  (value) => notifier.setBaseUrl(value),
                ),
              ),
              ShioriSettingRow(
                title: ko ? '리랭크 모델' : 'Rerank model',
                icon: Symbols.speed_rounded,
                subtitle: settings.rerankModel,
                enabled: true,
                onTap: () => _edit(
                  ko ? '리랭크 모델' : 'Rerank model',
                  settings.rerankModel,
                  (value) => notifier.setRerankModel(value),
                ),
              ),
              ShioriSettingRow(
                title: ko ? '임베딩 모델' : 'Embedding model',
                icon: Symbols.memory_rounded,
                subtitle: settings.embedModel,
                enabled: true,
                onTap: () => _edit(
                  ko ? '임베딩 모델' : 'Embedding model',
                  settings.embedModel,
                  (value) => notifier.setEmbedModel(value),
                ),
              ),
              ShioriSettingRow(
                title: ko ? '연결 테스트' : 'Connection test',
                icon: Symbols.search_rounded,
                subtitle: _probe,
                enabled: !_testing,
                onTap: () => _runProbe(settings),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              ko
                  ? '리랭크 모델이 응답하지 않으면 임베딩 코사인 유사도로 대신 정렬하고, 둘 다 실패하면 원래 순서를 유지합니다. 외부 자막 검색은 imdbapi.dev가 응답하지 않을 때 Anissia(한국어 제목)→AniList(원제)→OpenSubtitles 순으로 찾습니다.'
                  : 'When the rerank model fails the embedding cosine takes over; when both fail the original order stays. External subtitle search falls back to Anissia (Korean title) → AniList (original title) → OpenSubtitles when imdbapi.dev does not answer.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
