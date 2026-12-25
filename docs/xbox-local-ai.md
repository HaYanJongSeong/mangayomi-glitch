# Xbox local AI: subtitle reranking

External subtitle search (`Settings › Glitch › Xbox local AI`, stored in
`glitch_xbox_ai.json`) can ask the LAN xllama server
(`http://192.168.0.7:11434/v1` by default) to re-rank its candidates:

| Setting | Default | Used for |
| --- | --- | --- |
| `enabled` | off | master switch; off keeps the provider order |
| `base_url` | `http://192.168.0.7:11434/v1` | OpenAI-compatible xllama endpoint |
| `embed_model` | `embed-bge-m3` | cosine pre-ranking + cache key |
| `rerank_model` | `rerank-bge-v2-m3` | rerank of the shortlist |

## Flow

`xboxRankTextsGlitch` embeds the query and every document in one batched
`/embeddings` request, takes the closest `rerankTopK` (default 8) by cosine
similarity, and sends only that shortlist to `/rerank`. When the rerank model
fails, the embedding order is kept; when both fail, the provider's original
order is returned. All candidates are still returned, just reordered.

Embeddings are cached on disk in `glitch_xbox_ai_embeddings.json` (model + exact
text key, 512 entries, atomic JSON writes). Repeated searches — which see the
same Anissia / AniList / OpenSubtitles candidates — only embed new titles; a
corrupt or missing cache never breaks subtitle search.

Wired into the subtitle search chain (`subtitle_match_glitch.dart`):

* `searchSubtitleTitlesGlitch`: imdbapi.dev results, and the Anissia fallback
  titles;
* `fetchSubtitleEpisodesGlitch`: AniList candidate resolution;
* `fetchSubtitleFilesGlitch`: OpenSubtitles subtitle file ranking.

## Remaining work

Not part of this change (kept as follow-ups):

* LilacAnime-style matching/source work beyond the current Anissia → AniList →
  OpenSubtitles chain;
* STT (xllama `whisper-small-dml-fp16`) inside the app;
* image generation (xllama SD-Turbo) inside the app.

Manual UI check of the settings screen and a live xllama search has not been
done by the agent (the app is not launched from these sessions).
