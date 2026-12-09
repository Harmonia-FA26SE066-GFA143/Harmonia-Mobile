import 'package:flutter/material.dart' hide MaterialType;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/widgets/member_choir_visuals.dart';
import '../../../core/di/core_providers.dart';
import '../../../core/errors/error_messages.dart';
import '../../music/data/music_dto.dart';
import '../../music/data/music_repository.dart';
import '../data/practice_models.dart';

bool _isPdf(MusicMaterialDetailDto material) =>
    material.fileName.toLowerCase().endsWith('.pdf');

final _practiceMaterialsProvider = FutureProvider.autoDispose
    .family<List<MusicMaterialDetailDto>, String>((ref, songId) async {
      ref.watch(
        sessionManagerProvider.select((session) => session.sessionEpoch),
      );
      final repository = ref.watch(musicRepositoryProvider);
      final materials = <String, MusicMaterialDetailDto>{};
      var page = 1;
      while (ref.mounted) {
        final result = await repository.getMyMaterialsPage(
          SearchMusicMaterialsRequest(songId: songId, pageNumber: page),
        );
        for (final material in result.items) {
          if (material.songId == songId &&
              (_isPdf(material) ||
                  material.materialType == MaterialType.interactiveScore)) {
            materials[material.id] = material;
          }
        }
        if (!result.hasNextPage || result.pageNumber < page) break;
        page = result.pageNumber + 1;
      }
      return materials.values.toList();
    }, retry: (_, _) => null);

class PracticeMaterialsPanel extends ConsumerWidget {
  const PracticeMaterialsPanel({
    super.key,
    required this.songId,
    required this.attachedMaterials,
    required this.canOpen,
    this.inlineScoreId,
    this.onOpenInlineScore,
  });

  final String? songId;
  final List<PracticeMaterial> attachedMaterials;
  final bool canOpen;
  final String? inlineScoreId;
  final VoidCallback? onOpenInlineScore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = songId;
    final provider = id == null || id.isEmpty
        ? null
        : _practiceMaterialsProvider(id);
    final result = provider == null ? null : ref.watch(provider);
    final materials = result?.value ?? const <MusicMaterialDetailDto>[];
    final pdfs = materials.where(_isPdf);
    final scores = {
      for (final material in attachedMaterials)
        if (material.type == MaterialType.interactiveScore)
          material.id: material.title,
      for (final material in materials)
        if (material.materialType == MaterialType.interactiveScore)
          material.id: material.title,
    };
    final loading = result?.isLoading == true;
    final error = result?.error;
    if (pdfs.isEmpty && scores.isEmpty && !loading && error == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              Semantics(
                header: true,
                child: Row(
                  spacing: 8,
                  children: [
                    const Icon(
                      Icons.tune_rounded,
                      color: MemberChoirStyle.wine,
                    ),
                    Expanded(
                      child: Text(
                        'Tài liệu đi kèm',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
              ),
              for (final pdf in pdfs)
                _materialTile(
                  title: pdf.title,
                  label: 'Bản nhạc PDF',
                  icon: Icons.picture_as_pdf_outlined,
                  onTap: () => context.push(
                    Uri(
                      pathSegments: ['', 'music-material', pdf.id],
                      queryParameters: {'songId': id!, 'read': '1'},
                    ).toString(),
                  ),
                ),
              for (final score in scores.entries)
                _materialTile(
                  title: score.value,
                  label: MaterialType.interactiveScore.label,
                  icon: Icons.music_note_outlined,
                  onTap: score.key == inlineScoreId
                      ? onOpenInlineScore
                      : () => context.push(
                          Uri(
                            pathSegments: ['', 'interactive-score', score.key],
                          ).toString(),
                        ),
                ),
              if (loading)
                const LinearProgressIndicator(
                  semanticsLabel: 'Đang tải tài liệu',
                ),
              if (error != null && provider != null) ...[
                Text(
                  ErrorMessages.forException(
                    error,
                    defaultMessage: 'Không thể tải tài liệu đi kèm.',
                  ),
                ),
                TextButton(
                  onPressed: canOpen ? () => ref.invalidate(provider) : null,
                  child: const Text('Thử lại'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _materialTile({
    required String title,
    required String label,
    required IconData icon,
    required VoidCallback? onTap,
  }) => ListTile(
    tileColor: MemberChoirStyle.paper,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    leading: Icon(icon, color: MemberChoirStyle.wine),
    title: Text(title),
    subtitle: Text(label),
    trailing: const Icon(Icons.chevron_right_rounded),
    enabled: canOpen,
    onTap: canOpen ? onTap : null,
  );
}
