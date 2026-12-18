import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/di/core_providers.dart';
import '../../../core/errors/app_exceptions.dart';
import 'calendar_api_service.dart';
import 'calendar_dto.dart';
import 'calendar_member_dto.dart';
import 'liturgical_models.dart';

abstract class CalendarRepository {
  Future<MemberEventDetail> getEventDetail(String id);
  Future<MemberRehearsalDetail> getRehearsalDetail(String id);
  Future<PublicAppSettings> getPublicSettings();
  Future<List<RehearsalSong>> getRehearsalSongs(String id);
  Future<List<RehearsalRecording>> getRehearsalRecordings(String id);
  Future<LiturgicalEvent> getUpcomingEvent();
  Future<List<LiturgicalEvent>> getEvents();
  Future<List<RehearsalSession>> getRehearsals({
    String? fromDate,
    String? toDate,
  });
  Future<void> updateParticipation(
    String eventId,
    ParticipationStatus status, {
    String? note,
  });
}

class CalendarRepositoryImpl implements CalendarRepository {
  final CalendarApiService apiService;

  CalendarRepositoryImpl({required this.apiService});

  @override
  Future<LiturgicalEvent> getUpcomingEvent() async {
    final events = await getEvents();
    if (events.isEmpty) {
      throw const AppException(
        code: 'NO_UPCOMING_EVENT',
        message: 'Không có sự kiện phụng vụ sắp tới.',
      );
    }
    return events.first;
  }

  @override
  Future<List<LiturgicalEvent>> getEvents() async {
    final epoch = apiService.sessionEpoch;
    final results = await Future.wait<Object>([
      apiService.getUpcomingEvents(),
      apiService.getMyParticipations(),
      apiService.getMyAssignments(),
    ]);
    final rawList = results[0] as List<Map<String, dynamic>>;
    final participations = {
      for (final item in results[1] as List<MyParticipation>)
        item.eventId: item,
    };
    final assignments = {
      for (final item in results[2] as List<MyAssignedEvent>)
        item.eventId: item.assignments,
    };
    if (apiService.sessionEpoch != epoch) throw const UnauthorizedException();
    if (apiService.isChoirMember) {
      final missingIds = rawList
          .map((event) => event['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty && assignments[id]?.isNotEmpty != true)
          .toSet()
          .toList();
      // The upcoming assignment endpoint omits reopened rosters, but event
      // details still include active assignments that were already notified.
      // Reconcile missing rows using the same endpoint as the detail screen.
      const batchSize = 4;
      for (var i = 0; i < missingIds.length; i += batchSize) {
        if (apiService.sessionEpoch != epoch) {
          throw const UnauthorizedException();
        }
        await Future.wait(
          missingIds.skip(i).take(batchSize).map((id) async {
            try {
              final detail = await apiService.getEventDetail(id);
              assignments[id] = detail.assignments;
            } on NotFoundException {
              // The event may have become unavailable since the list loaded.
            }
          }),
        );
      }
      if (apiService.sessionEpoch != epoch) throw const UnauthorizedException();
    }
    return rawList.map((map) {
      final id = map['id']?.toString() ?? '';
      final title = map['title']?.toString() ?? 'Thánh lễ';
      final location = map['locationName']?.toString() ?? '';
      final eventDateStr = map['eventDate']?.toString();
      final timeStr = map['time']?.toString() ?? '';
      final parsedDate = eventDateStr != null
          ? DateTime.tryParse(eventDateStr)
          : null;

      return LiturgicalEvent(
        id: id,
        title: title,
        categoryName: 'PHỤNG VỤ',
        seasonName: '',
        date:
            parsedDate ??
            (throw const FormatException('Event date is missing.')),
        timeRange: timeStr,
        location: location,
        assignedVocalPart:
            assignments[id]?.map((a) => a.skillName).toSet().join(', ') ?? '',
        participationStatus:
            participations[id]?.status ?? ParticipationStatus.unknown,
        participationNote: participations[id]?.note,
        canRespond: participations[id]?.canRespond ?? false,
        cannotRespondReason:
            participations[id]?.cannotRespondReason ??
            (participations[id] == null
                ? 'EVENT_PARTICIPATION_NOT_INVITED'
                : null),
        hasApprovedSongList: false,
      );
    }).toList();
  }

  @override
  Future<List<RehearsalSession>> getRehearsals({
    String? fromDate,
    String? toDate,
  }) async {
    final rawList = await apiService.getUpcomingRehearsals(
      fromDate: fromDate,
      toDate: toDate,
    );
    return rawList.map((map) {
      final id = map['id']?.toString() ?? '';
      final location = map['locationName']?.toString() ?? 'Nhà thờ';
      final note = map['note']?.toString();
      final startTimeStr = map['startTime']?.toString();
      final endTimeStr = map['endTime']?.toString();
      final start = startTimeStr != null
          ? DateTime.tryParse(startTimeStr)?.toLocal()
          : null;
      final end = endTimeStr != null
          ? DateTime.tryParse(endTimeStr)?.toLocal()
          : null;

      final songsList =
          (map['songs'] as List?)
              ?.map((s) => s is Map ? s['songTitle']?.toString() ?? '' : '')
              .where((s) => s.isNotEmpty)
              .toList() ??
          [];

      String timeRange = '';
      if (start != null && end != null) {
        timeRange =
            '${DateFormat('HH:mm').format(start)} – ${DateFormat('HH:mm').format(end)}';
      } else if (start != null) {
        timeRange = DateFormat('HH:mm').format(start);
      }

      return RehearsalSession(
        id: id,
        title: map['isJoint'] == true ? 'Buổi tập chung' : 'Buổi tập hát',
        note: note,
        date:
            start ??
            (throw const FormatException('Rehearsal start time is missing.')),
        endTime: end,
        timeRange: timeRange,
        location: location,
        contentSummary: songsList.isNotEmpty
            ? songsList.join(', ')
            : 'Tập hát theo lịch',
        attendanceStatus: 'Chưa có dữ liệu điểm danh',
      );
    }).toList();
  }

  @override
  Future<void> updateParticipation(
    String eventId,
    ParticipationStatus status, {
    String? note,
  }) async {
    final epoch = apiService.sessionEpoch;
    final invitations = await apiService.getMyParticipations();
    if (apiService.sessionEpoch != epoch) throw const UnauthorizedException();
    final invitation = invitations
        .where((p) => p.eventId == eventId)
        .firstOrNull;
    if (invitation == null || !invitation.canRespond) {
      throw ValidationException(
        code:
            invitation?.cannotRespondReason ??
            (invitation == null
                ? 'EVENT_PARTICIPATION_NOT_INVITED'
                : 'EVENT_PARTICIPATION_CLOSED'),
        message: 'This invitation cannot be answered.',
      );
    }
    if (status == ParticipationStatus.confirmed &&
        invitation.status == status) {
      throw const ValidationException(
        code: 'EVENT_PARTICIPATION_ALREADY_RESPONDED',
      );
    }
    final responseNote = note?.trim() ?? invitation.note;
    await apiService.respondParticipation(
      eventId,
      status,
      note: responseNote?.isNotEmpty == true ? responseNote : null,
      expectedSessionEpoch: epoch,
    );
  }

  @override
  Future<MemberEventDetail> getEventDetail(String id) async {
    final epoch = apiService.sessionEpoch;
    final detail = await apiService.getEventDetail(id);
    if (apiService.sessionEpoch != epoch) throw const UnauthorizedException();
    if (detail.assignments.isNotEmpty || !apiService.isChoirMember) {
      return detail;
    }

    final List<MyAssignedEvent> assignments;
    try {
      assignments = await apiService.getMyAssignments();
    } on AppException {
      if (apiService.sessionEpoch != epoch) throw const UnauthorizedException();
      return detail;
    }
    if (apiService.sessionEpoch != epoch) throw const UnauthorizedException();
    final assigned = assignments
        .where((event) => event.eventId == id)
        .firstOrNull;
    return assigned == null
        ? detail
        : detail.withAssignments(assigned.assignments);
  }

  @override
  Future<MemberRehearsalDetail> getRehearsalDetail(String id) =>
      apiService.getRehearsalDetail(id);

  @override
  Future<PublicAppSettings> getPublicSettings() =>
      apiService.getPublicSettings();
  @override
  Future<List<RehearsalSong>> getRehearsalSongs(String id) =>
      apiService.getRehearsalSongs(id);
  @override
  Future<List<RehearsalRecording>> getRehearsalRecordings(String id) =>
      apiService.getRehearsalRecordings(id);
}

final calendarApiServiceProvider = Provider<CalendarApiService>((ref) {
  final client = ref.watch(apiClientProvider);
  return CalendarApiService(client);
});

final calendarRepositoryProvider = Provider<CalendarRepository>((ref) {
  ref.watch(sessionManagerProvider.select((s) => s.sessionEpoch));
  final apiService = ref.watch(calendarApiServiceProvider);
  return CalendarRepositoryImpl(apiService: apiService);
});

class CalendarNotifier extends Notifier<AsyncValue<List<LiturgicalEvent>>> {
  int _generation = 0;
  final Map<String, Future<void>> _pending = {};

  @override
  AsyncValue<List<LiturgicalEvent>> build() {
    ref.watch(sessionManagerProvider.select((s) => s.sessionEpoch));
    _pending.clear();
    loadEvents();
    return const AsyncValue.loading();
  }

  Future<void> loadEvents() async {
    final generation = ++_generation;
    final session = ref.read(sessionManagerProvider);
    final epoch = session.sessionEpoch;
    state = const AsyncValue.loading();
    try {
      final list = await ref.read(calendarRepositoryProvider).getEvents();
      if (ref.mounted &&
          generation == _generation &&
          epoch == session.sessionEpoch) {
        state = AsyncValue.data(list);
      }
    } catch (error, stack) {
      if (ref.mounted &&
          generation == _generation &&
          epoch == session.sessionEpoch) {
        state = AsyncValue.error(error, stack);
      }
    }
  }

  Future<void> setParticipation(
    String eventId,
    ParticipationStatus status, {
    String? note,
  }) {
    if (_pending.containsKey(eventId)) return _pending[eventId]!;
    final session = ref.read(sessionManagerProvider);
    final epoch = session.sessionEpoch;
    final repository = ref.read(calendarRepositoryProvider);
    late final Future<void> request;
    request = Future<void>.microtask(() async {
      try {
        await repository.updateParticipation(eventId, status, note: note);
      } finally {
        if (ref.mounted && epoch == session.sessionEpoch) {
          ref.invalidate(eventDetailProvider(eventId));
          // Re-read status and permissions after a write or a rejected preflight.
          await loadEvents();
        }
        if (identical(_pending[eventId], request)) _pending.remove(eventId);
      }
    });
    _pending[eventId] = request;
    return request;
  }
}

final calendarNotifierProvider =
    NotifierProvider<CalendarNotifier, AsyncValue<List<LiturgicalEvent>>>(
      CalendarNotifier.new,
    );

final rehearsalsProvider = FutureProvider<List<RehearsalSession>>((ref) {
  return ref.watch(calendarRepositoryProvider).getRehearsals();
});

typedef RehearsalDateRange = ({String fromDate, String toDate});

final rehearsalsForRangeProvider = FutureProvider.autoDispose
    .family<List<RehearsalSession>, RehearsalDateRange>((ref, range) {
      return ref
          .watch(calendarRepositoryProvider)
          .getRehearsals(fromDate: range.fromDate, toDate: range.toDate);
    });
final eventDetailProvider = FutureProvider.autoDispose
    .family<MemberEventDetail, String>((ref, id) {
      return ref.watch(calendarRepositoryProvider).getEventDetail(id);
    });
final rehearsalDetailProvider = FutureProvider.autoDispose
    .family<MemberRehearsalDetail, String>((ref, id) {
      return ref.watch(calendarRepositoryProvider).getRehearsalDetail(id);
    });
final rehearsalProgramNameProvider = FutureProvider.autoDispose
    .family<String?, String>((ref, rehearsalId) async {
      ref.watch(
        sessionManagerProvider.select((session) => session.sessionEpoch),
      );
      final repository = ref.watch(calendarRepositoryProvider);
      final cachedEvents = ref.exists(calendarNotifierProvider)
          ? ref.read(calendarNotifierProvider).value
          : null;
      final events = cachedEvents ?? await repository.getEvents();
      // A standalone rehearsal response does not identify its program.
      // Match the ID against published event details instead of guessing by date.
      for (final event in events) {
        if (!ref.mounted) return null;
        try {
          final detail = await repository.getEventDetail(event.id);
          if (detail.rehearsals.any(
            (item) => item.rehearsal.id == rehearsalId,
          )) {
            return detail.programName;
          }
        } on NotFoundException {
          // The event may have become unavailable after loading the calendar.
        }
      }
      return null;
    }, retry: (_, _) => null);
final publicAppSettingsProvider = FutureProvider<PublicAppSettings>((ref) {
  return ref.watch(calendarRepositoryProvider).getPublicSettings();
});
final rehearsalSongsProvider = FutureProvider.autoDispose
    .family<List<RehearsalSong>, String>((ref, id) {
      return ref.watch(calendarRepositoryProvider).getRehearsalSongs(id);
    });
final rehearsalRecordingsProvider = FutureProvider.autoDispose
    .family<List<RehearsalRecording>, String>((ref, id) {
      return ref.watch(calendarRepositoryProvider).getRehearsalRecordings(id);
    });
