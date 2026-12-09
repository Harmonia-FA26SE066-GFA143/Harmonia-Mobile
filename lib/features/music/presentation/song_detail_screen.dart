import 'package:flutter/material.dart' hide MaterialType;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/widgets/harmonia_refresh_indicator.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/widgets/app_page_header.dart';
import '../../../app/widgets/harmonia_svg_art.dart';
import '../../../app/widgets/member_choir_visuals.dart';
import '../../../app/widgets/stitch_entrance.dart';
import '../../../core/errors/error_messages.dart';
import '../../calendar/data/calendar_repository.dart'
    show publicAppSettingsProvider;
import '../data/music_dto.dart';
import '../data/song_models.dart' show SongListItem;
import 'music_library_notifier.dart';
import 'music_tile_icon.dart';
import 'reference_audio_panel.dart';

class SongDetailScreen extends ConsumerWidget {
  const SongDetailScreen({super.key, required this.songId, this.rehearsalNote});

  final String songId;
  final String? rehearsalNote;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = songDetailProvider(songId);
    final detail = ref.watch(provider);
    final song = detail.asData?.value;
    final choirName =
        ref.watch(publicAppSettingsProvider).asData?.value.choirName.trim() ??
        '';
    final sheet = song?.materials
        .where((item) => item.materialType == MaterialType.sheetMusic)
        .firstOrNull;
    final score = song?.materials
        .where((item) => item.materialType == MaterialType.interactiveScore)
        .firstOrNull;

    final scaffold = Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppPageHeader(
        gradient: MemberChoirStyle.header,
        titleFontFamily: MemberChoirStyle.displayFont,
        titleSpacing: 20,
        showChantMotif: true,
        chantRightPadding: 7,
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (choirName.isNotEmpty)
              Text(
                choirName.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.labelSmall.copyWith(
                  color: const Color(0xE6FFDF98),
                  fontSize: 10,
                  letterSpacing: 1.0,
                  fontWeight: FontWeight.w700,
                ),
              ),
            const Text(
              'Chi tiết bài hát',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: AntiphonaryBackground(
          child: detail.when(
            loading: () => const Center(
              child: HarmoniaNeumeSpinner(color: MemberChoirStyle.wine),
            ),
            error: (error, _) => Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      ErrorMessages.forException(error),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: MemberChoirStyle.wine,
                      ),
                      onPressed: () => ref.invalidate(provider),
                      child: const Text('Thử lại'),
                    ),
                  ],
                ),
              ),
            ),
            data: (song) {
              if (song == null) {
                return const Center(child: Text('Không tìm thấy bài hát'));
              }
              final audio = song.materials
                  .where(
                    (item) => item.materialType == MaterialType.sampleAudio,
                  )
                  .toList();
              final scores = song.materials
                  .where(
                    (item) =>
                        item.materialType == MaterialType.interactiveScore,
                  )
                  .toList();
              final sheets = song.materials
                  .where((item) => item.materialType == MaterialType.sheetMusic)
                  .toList();
              final documents = song.materials
                  .where(
                    (item) =>
                        item.materialType != MaterialType.interactiveScore &&
                        item.materialType != MaterialType.sheetMusic &&
                        item.materialType != MaterialType.sampleAudio,
                  )
                  .toList();
              final hasDirectorNote =
                  song.lyrics.trim().isNotEmpty ||
                  (song.note?.trim().isNotEmpty == true) ||
                  (rehearsalNote?.trim().isNotEmpty == true);

              return HarmoniaRefreshIndicator(
                color: MemberChoirStyle.wine,
                onRefresh: () async => await ref.refresh(provider.future),
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: AppSpacing.pageInsets,
                  children: [
                    StitchEntrance(child: _SongOverview(song: song)),
                    if (audio.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      EmbeddedReferenceAudioCard(
                        songId: songId,
                        tracks: audio,
                        onOpenMaterial: (id) =>
                            _openMaterial(context, id, songId),
                      ),
                    ],
                    if (scores.isNotEmpty || sheets.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _ScoreAndSheetSection(
                        song: song,
                        songId: songId,
                        scores: scores,
                        sheets: sheets,
                        onOpenScore: (id) => _openScore(context, id),
                        onOpenMaterial: (id) => _openMaterial(
                          context,
                          id,
                          songId,
                          readPdf: sheets.any(
                            (sheet) =>
                                sheet.id == id &&
                                sheet.fileName.toLowerCase().endsWith('.pdf'),
                          ),
                        ),
                      ),
                    ],
                    if (documents.isNotEmpty || song.materials.isEmpty) ...[
                      const SizedBox(height: 16),
                      _DocumentsSection(
                        songId: songId,
                        songHasNoMaterials: song.materials.isEmpty,
                        documents: documents,
                      ),
                    ],
                    if (hasDirectorNote) ...[
                      const SizedBox(height: 16),
                      _DirectorNoteSection(
                        song: song,
                        rehearsalNote: rehearsalNote,
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ),
      bottomNavigationBar: sheet == null && score == null
          ? null
          : DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.96),
                border: const Border(top: BorderSide(color: Color(0x4DC6C6CE))),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x0F000000),
                    blurRadius: 16,
                    offset: Offset(0, -4),
                  ),
                ],
              ),
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: Row(
                  spacing: 12,
                  children: [
                    if (sheet != null || score != null)
                      Expanded(
                        child: FilledButton.icon(
                          style:
                              FilledButton.styleFrom(
                                backgroundColor: MemberChoirStyle.accent,
                                foregroundColor: Colors.white,
                                minimumSize: const Size(0, 44),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 10,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ).copyWith(
                                backgroundColor:
                                    WidgetStateProperty.resolveWith((states) {
                                      if (states.contains(
                                            WidgetState.hovered,
                                          ) ||
                                          states.contains(
                                            WidgetState.pressed,
                                          )) {
                                        return MemberChoirStyle.wine;
                                      }
                                      return MemberChoirStyle.accent;
                                    }),
                              ),
                          onPressed: sheet != null
                              ? () => _openMaterial(
                                  context,
                                  sheet.id,
                                  songId,
                                  readPdf: sheet.fileName
                                      .toLowerCase()
                                      .endsWith('.pdf'),
                                )
                              : () => _openScore(context, score!.id),
                          icon: Icon(
                            sheet != null
                                ? Icons.menu_book_rounded
                                : Icons.piano_rounded,
                            size: 18,
                          ),
                          label: Text(
                            sheet != null ? 'Mở bản phổ' : 'Mở trình phát nốt',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
    return Theme(data: MemberChoirStyle.theme(context), child: scaffold);
  }

  static void _openMaterial(
    BuildContext context,
    String id,
    String songId, {
    bool readPdf = false,
  }) => context.push(
    Uri(
      pathSegments: ['', 'music-material', id],
      queryParameters: {'songId': songId, if (readPdf) 'read': '1'},
    ).toString(),
  );

  static void _openScore(BuildContext context, String id) =>
      context.push('/interactive-score/${Uri.encodeComponent(id)}');
}

class _SongOverview extends StatelessWidget {
  const _SongOverview({required this.song});

  final SongListItem song;

  @override
  Widget build(BuildContext context) {
    final classification = song.classification;
    final topBadges = [
      ...?classification?.liturgicalSeasons.map((season) => season.name),
      ...?classification?.liturgicalSlots.map((slot) => slot.name),
    ].where((tag) => tag.trim().isNotEmpty).toSet();
    final subTags = [
      ...?classification?.songThemes.map((t) => t.name),
      ...?classification?.massTypes.map((m) => m.name),
      ...?classification?.ceremonyTypes.map((c) => c.name),
      ...?classification?.vocalRequirements.map((v) => v.skillName),
    ].where((tag) => tag.trim().isNotEmpty).toSet();

    final facts = [
      if (song.composer.trim().isNotEmpty)
        (Icons.edit_note_rounded, 'Tác giả', song.composer.trim()),
      if (song.lyricist.trim().isNotEmpty)
        (Icons.lyrics_outlined, 'Lời', song.lyricist.trim()),
      if (song.tone.trim().isNotEmpty)
        (Icons.music_note_rounded, 'Điệu thức (Key)', song.tone.trim()),
      if (song.tempo.trim().isNotEmpty)
        (Icons.speed_rounded, 'Nhịp & Sắc thái', song.tempo.trim()),
      if (song.materials.isNotEmpty)
        (
          Icons.library_music_outlined,
          'Tài liệu của bạn',
          '${song.materials.length} tài liệu',
        ),
    ];

    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: MemberChoirStyle.panelBorder,
        boxShadow: const [
          BoxShadow(
            color: Color(0x0F1B2541),
            blurRadius: 20,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Stack(
              children: [
                const Positioned.fill(
                  child: MemberChoirArt(
                    artwork: MemberChoirArtwork.song,
                    height: 176,
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        Color(0xE66D2636),
                        Color(0x666D2636),
                        Color(0x33000000),
                      ],
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 176),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        if (topBadges.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: MemberChoirStyle.paper.withValues(
                                alpha: 0.94,
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 6,
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFF2E7D32),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                Flexible(
                                  child: Text(
                                    topBadges.join(' • ').toUpperCase(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFF1B2541),
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          const SizedBox(height: 8),
                        const SizedBox(height: 24),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (subTags.isNotEmpty) ...[
                              Text(
                                subTags.join(' · ').toUpperCase(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFFFFDF98),
                                  letterSpacing: 1.0,
                                ),
                              ),
                              const SizedBox(height: 4),
                            ],
                            Text(
                              song.title,
                              style: AppTypography.headlineSmall.copyWith(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                fontFamily: MemberChoirStyle.displayFont,
                                height: 1.25,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (facts.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(14),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final half =
                        constraints.maxWidth >= 270 &&
                        MediaQuery.textScalerOf(context).scale(14) < 23;
                    final width = half
                        ? (constraints.maxWidth - 10) / 2
                        : constraints.maxWidth;
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final (icon, label, value) in facts)
                          Container(
                            width: width,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: MemberChoirStyle.paper,
                              borderRadius: BorderRadius.circular(12),
                              border: MemberChoirStyle.panelBorder,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              spacing: 8,
                              children: [
                                Icon(
                                  icon,
                                  color: MemberChoirStyle.accent,
                                  size: 18,
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        label.toUpperCase(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTypography.labelSmall
                                            .copyWith(
                                              color: const Color(0xFF76767E),
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      Text(
                                        value,
                                        style: AppTypography.bodySmall.copyWith(
                                          color: const Color(0xFF111C2D),
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ScoreAndSheetSection extends StatelessWidget {
  const _ScoreAndSheetSection({
    required this.song,
    required this.songId,
    required this.scores,
    required this.sheets,
    required this.onOpenScore,
    required this.onOpenMaterial,
  });

  final SongListItem song;
  final String songId;
  final List<MusicMaterialDto> scores;
  final List<MusicMaterialDto> sheets;
  final ValueChanged<String> onOpenScore;
  final ValueChanged<String> onOpenMaterial;

  String? _formatSize(int? bytes) {
    if (bytes == null || bytes <= 0) return null;
    if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final total = scores.length + sheets.length;
    return _SongCardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            children: [
              const Icon(
                Icons.menu_book_rounded,
                color: MemberChoirStyle.accent,
                size: 22,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  scores.isNotEmpty ? 'Bản Phổ Tương Tác' : 'Bản Phổ Nhạc',
                  style: AppTypography.titleMedium.copyWith(
                    color: const Color(0xFF111C2D),
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                '$total tài liệu',
                style: const TextStyle(
                  color: MemberChoirStyle.accent,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          for (final item in scores)
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFFFAF8F5),
                borderRadius: BorderRadius.circular(12),
                border: MemberChoirStyle.panelBorder,
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onOpenScore(item.id),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 10,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                [
                                  'BẢN NHẠC TƯƠNG TÁC',
                                  if (item.targetSkillName?.trim().isNotEmpty ==
                                      true)
                                    item.targetSkillName!.trim().toUpperCase(),
                                ].join(' • '),
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Color(0xFF76767E),
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ),
                            if (song.tone.trim().isNotEmpty)
                              Text(
                                song.tone.trim(),
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: MemberChoirStyle.accent,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                          ],
                        ),
                        const Divider(height: 1, color: Color(0xFFE6E1D8)),
                        Row(
                          children: [
                            const MusicTileIcon(
                              materialType: MaterialType.interactiveScore,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.title,
                                    style: AppTypography.labelLarge.copyWith(
                                      color: const Color(0xFF111C2D),
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const Text(
                                    'Xem cao độ & đồng bộ nốt theo audio',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF45464D),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => onOpenMaterial(item.id),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF111C2D),
                                backgroundColor: Colors.white,
                                side: MemberChoirStyle.buttonBorder,
                                minimumSize: const Size(0, 36),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              icon: const Icon(
                                Icons.description_outlined,
                                size: 16,
                              ),
                              label: const Text(
                                'Tài liệu',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            FilledButton.icon(
                              onPressed: () => onOpenScore(item.id),
                              style: FilledButton.styleFrom(
                                backgroundColor: MemberChoirStyle.accent,
                                foregroundColor: Colors.white,
                                minimumSize: const Size(0, 36),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              icon: const Icon(Icons.piano_rounded, size: 16),
                              label: const Text(
                                'Mở trình phát nốt',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          for (final item in sheets)
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFFFAF8F5),
                borderRadius: BorderRadius.circular(12),
                border: MemberChoirStyle.panelBorder,
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onOpenMaterial(item.id),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 10,
                      children: [
                        Row(
                          children: [
                            const MusicTileIcon(
                              materialType: MaterialType.sheetMusic,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.title,
                                    style: AppTypography.labelLarge.copyWith(
                                      color: const Color(0xFF111C2D),
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    [
                                      'Bản phổ PDF',
                                      if (item.targetSkillName
                                              ?.trim()
                                              .isNotEmpty ==
                                          true)
                                        item.targetSkillName!.trim(),
                                      ?_formatSize(item.fileSizeBytes),
                                    ].join(' • '),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF45464D),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: FilledButton.icon(
                            onPressed: () => onOpenMaterial(item.id),
                            style: FilledButton.styleFrom(
                              backgroundColor: MemberChoirStyle.accent,
                              foregroundColor: Colors.white,
                              minimumSize: const Size(0, 36),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            icon: const Icon(
                              Icons.picture_as_pdf_rounded,
                              size: 16,
                            ),
                            label: const Text(
                              'Mở bản phổ',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DocumentsSection extends StatelessWidget {
  const _DocumentsSection({
    required this.songId,
    required this.songHasNoMaterials,
    required this.documents,
  });

  final String songId;
  final bool songHasNoMaterials;
  final List<MusicMaterialDto> documents;

  @override
  Widget build(BuildContext context) {
    return _SongCardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            spacing: 8,
            children: [
              const Icon(
                Icons.description_outlined,
                size: 22,
                color: MemberChoirStyle.accent,
              ),
              Expanded(
                child: Text(
                  'Tài liệu học',
                  style: AppTypography.titleMedium.copyWith(
                    color: const Color(0xFF111C2D),
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          if (songHasNoMaterials)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFAF8F5),
                borderRadius: BorderRadius.circular(12),
                border: MemberChoirStyle.panelBorder,
              ),
              child: const Text(
                'Chưa có tài liệu phù hợp với kỹ năng của bạn cho bài hát này.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Color(0xFF45464D)),
              ),
            ),
          for (final material in documents)
            _SongMaterialCard(material: material, songId: songId),
        ],
      ),
    );
  }
}

class _DirectorNoteSection extends StatelessWidget {
  const _DirectorNoteSection({required this.song, this.rehearsalNote});

  final SongListItem song;
  final String? rehearsalNote;

  @override
  Widget build(BuildContext context) {
    final notes = {
      song.lyrics.trim(),
      song.note?.trim() ?? '',
      rehearsalNote?.trim() ?? '',
    }.where((note) => note.isNotEmpty);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: MemberChoirStyle.panelBorder,
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A1B2541),
            blurRadius: 20,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(
              left: BorderSide(color: MemberChoirStyle.accent, width: 4),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    const Icon(
                      Icons.forum_outlined,
                      size: 20,
                      color: MemberChoirStyle.accent,
                    ),
                    Expanded(
                      child: Text(
                        'Ghi chú & Dặn dò',
                        style: AppTypography.titleMedium.copyWith(
                          color: const Color(0xFF111C2D),
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                for (final note in notes) _noteQuote(note),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _noteQuote(String text) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xFFFAF8F5),
      borderRadius: BorderRadius.circular(12),
      border: MemberChoirStyle.panelBorder,
    ),
    child: Text(
      text,
      style: AppTypography.bodyMedium.copyWith(
        color: const Color(0xFF45464D),
        fontSize: 13,
        fontStyle: FontStyle.italic,
        height: 1.45,
      ),
    ),
  );
}

class _SongCardShell extends StatelessWidget {
  const _SongCardShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: MemberChoirStyle.panelBorder,
      boxShadow: const [
        BoxShadow(
          color: Color(0x0A1B2541),
          blurRadius: 20,
          offset: Offset(0, 4),
        ),
      ],
    ),
    child: Padding(padding: const EdgeInsets.all(16), child: child),
  );
}

class _SongMaterialCard extends StatelessWidget {
  const _SongMaterialCard({required this.material, required this.songId});
  final MusicMaterialDto material;
  final String songId;

  @override
  Widget build(BuildContext context) {
    final type = material.materialType;
    final progress = material is MusicMaterialDetailDto
        ? (material as MusicMaterialDetailDto).learningStatus
        : null;
    void open() => context.push(
      Uri(
        pathSegments: ['', 'music-material', material.id],
        queryParameters: {'songId': songId},
      ).toString(),
    );

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFFAF8F5),
        borderRadius: BorderRadius.circular(12),
        border: MemberChoirStyle.panelBorder,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    MusicTileIcon(materialType: type, size: 40),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            material.title,
                            style: AppTypography.labelLarge.copyWith(
                              color: const Color(0xFF111C2D),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            [
                              type.label,
                              ?material.targetSkillName,
                              ?progress?.label,
                            ].join(' • '),
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF76767E),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (material.lyricsText?.trim().isNotEmpty == true)
                  Container(
                    margin: const EdgeInsets.only(top: 10),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: MemberChoirStyle.panelBorder,
                    ),
                    child: Text(
                      material.lyricsText!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF45464D),
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: MemberChoirStyle.wine,
                      minimumSize: const Size(0, 34),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: Text(
                      type == MaterialType.lyrics
                          ? 'Xem toàn bộ lời hát'
                          : 'Mở tài liệu',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    onPressed: open,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
