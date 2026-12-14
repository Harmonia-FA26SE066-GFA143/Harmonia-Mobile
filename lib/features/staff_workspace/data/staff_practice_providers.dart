import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/core_providers.dart';
import '../../music/data/music_api_service.dart';
import '../../music/data/music_dto.dart';
import '../../music/data/score_package.dart';
import 'staff_operations_api.dart';
import 'staff_workspace_repository.dart';

final staffUpcomingPracticeEventsProvider = FutureProvider.autoDispose(
  (ref) => ref.watch(staffWorkspaceRepositoryProvider).upcomingPrograms(),
);

final staffPracticeAssignmentsProvider = FutureProvider.autoDispose.family(
  (Ref ref, (int, String?, PracticeFilters) filter) => ref
      .watch(staffOperationsApiProvider)
      .practiceAssignments(filter.$1, filter.$2, filters: filter.$3),
);

final staffPreparationProgressProvider = FutureProvider.autoDispose.family(
  (Ref ref, String id) =>
      ref.watch(staffOperationsApiProvider).preparationProgress(id),
);

final staffPracticeMaterialsProvider = FutureProvider.autoDispose.family((
  Ref ref,
  String songId,
) async {
  final api = ref.watch(staffOperationsApiProvider);
  final materials = <MusicMaterialDto>[];
  for (var page = 1; ; page++) {
    final result = await api.songMaterials(songId, page);
    materials.addAll(result.items);
    if (!result.hasNextPage) return materials;
  }
});

final staffPracticeScoreOutlineProvider = FutureProvider.autoDispose.family((
  Ref ref,
  String materialId,
) async {
  ref.watch(sessionManagerProvider.select((session) => session.sessionEpoch));
  final api = ref.watch(musicApiServiceProvider);
  final cancel = CancelToken();
  ref.onDispose(cancel.cancel);
  final metadata = await api.getMaterialScore(materialId, cancel);
  final count = await downloadScoreMeasureCount(metadata, cancel);
  return (measureCount: count, revision: metadata.revision);
});
