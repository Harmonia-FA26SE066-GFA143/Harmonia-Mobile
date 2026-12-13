import 'package:intl/intl.dart';

import 'calendar_dto.dart';
import 'liturgical_models.dart';
import 'liturgical_translator.dart';

class MyParticipation {
  final String participationId;
  final String eventId;
  final ParticipationStatus status;
  final DateTime requestedAt;
  final DateTime? respondedAt;
  final String? note;
  final bool canRespond;
  final String? cannotRespondReason;
  const MyParticipation({
    required this.participationId,
    required this.eventId,
    required this.status,
    required this.requestedAt,
    this.respondedAt,
    this.note,
    required this.canRespond,
    this.cannotRespondReason,
  });
  factory MyParticipation.fromJson(Map<String, dynamic> json) {
    final status = ParticipationStatus.fromWire(json['status']);
    return MyParticipation(
      participationId: json['participationId'] as String,
      eventId: json['eventId'] as String,
      status: status,
      requestedAt: DateTime.parse(json['requestedAt'] as String),
      respondedAt: json['respondedAt'] == null
          ? null
          : DateTime.parse(json['respondedAt'] as String),
      note: json['note'] as String?,
      canRespond:
          json['canRespond'] == true && status != ParticipationStatus.unknown,
      cannotRespondReason: json['cannotRespondReason'] as String?,
    );
  }
}

class MyAssignment {
  final String skillId;
  final String skillName;
  final String? songListItemId;
  final String? songTitle;
  final String? note;
  const MyAssignment({
    required this.skillId,
    required this.skillName,
    this.songListItemId,
    this.songTitle,
    this.note,
  });
  factory MyAssignment.fromJson(Map<String, dynamic> json) => MyAssignment(
    skillId: json['skillId'] as String,
    skillName: json['skillName'] as String,
    songListItemId: json['songListItemId'] as String?,
    songTitle: json['songTitle'] as String?,
    note: json['note'] as String?,
  );
}

class MyAssignedEvent {
  final String eventId;
  final DateTime date;
  final String time;
  final String? title;
  final String locationName;
  final List<MyAssignment> assignments;
  const MyAssignedEvent({
    required this.eventId,
    required this.date,
    required this.time,
    this.title,
    required this.locationName,
    required this.assignments,
  });
  factory MyAssignedEvent.fromJson(Map<String, dynamic> json) =>
      MyAssignedEvent(
        eventId: json['eventId'] as String,
        date: DateTime.parse(json['eventDate'] as String),
        time: json['time'] as String,
        title: json['title'] as String?,
        locationName: json['locationName'] as String,
        assignments: (json['assignments'] as List)
            .map(
              (item) =>
                  MyAssignment.fromJson(Map<String, dynamic>.from(item as Map)),
            )
            .toList(),
      );
}

class MemberEventDetail {
  final LiturgicalEvent event;
  final MyParticipation? participation;
  final List<MyAssignment> assignments;
  final List<MemberRehearsalDetail> rehearsals;
  final String? specialRequirements;
  final String? programName;
  const MemberEventDetail({
    required this.event,
    this.participation,
    required this.assignments,
    required this.rehearsals,
    this.specialRequirements,
    this.programName,
  });
  factory MemberEventDetail.fromJson(Map<String, dynamic> json) {
    final participation = json['participation'] == null
        ? null
        : MyParticipation.fromJson(
            Map<String, dynamic>.from(json['participation'] as Map),
          );
    final assignments = (json['assignments'] as List)
        .map(
          (row) => MyAssignment.fromJson(Map<String, dynamic>.from(row as Map)),
        )
        .toList();
    final id = json['id'] as String;
    final programName =
        [json['title'], json['massTypeName'], json['ceremonyTypeName']]
            .whereType<String>()
            .map((name) => name.trim())
            .where((name) => name.isNotEmpty)
            .firstOrNull;
    if (participation != null && participation.eventId != id) {
      throw const FormatException(
        'Participation belongs to a different event.',
      );
    }
    return MemberEventDetail(
      event: LiturgicalEvent(
        id: id,
        title: programName ?? 'Sự kiện phụng vụ',
        date: DateTime.parse(json['eventDate'] as String),
        timeRange: json['time'] as String,
        location: json['locationName'] as String,
        categoryName: LiturgicalTranslator.translateCategory(
          json['massTypeName'] as String? ??
              json['ceremonyTypeName'] as String?,
        ),
        seasonName: LiturgicalTranslator.translateSeason(
          json['liturgicalSeasonName'] as String? ?? '',
        ),
        assignedVocalPart: assignments
            .map((a) => a.skillName)
            .toSet()
            .join(', '),
        participationStatus:
            participation?.status ?? ParticipationStatus.unknown,
        participationNote: participation?.note,
        canRespond: participation?.canRespond ?? false,
        cannotRespondReason:
            participation?.cannotRespondReason ??
            (participation == null ? 'EVENT_PARTICIPATION_NOT_INVITED' : null),
        hasApprovedSongList: false,
      ),
      participation: participation,
      assignments: assignments,
      rehearsals: (json['rehearsals'] as List)
          .map(
            (row) => MemberRehearsalDetail.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .toList(),
      specialRequirements: json['specialRequirements'] as String?,
      programName: programName,
    );
  }

  MemberEventDetail withAssignments(List<MyAssignment> assignments) =>
      MemberEventDetail(
        event: event.copyWith(
          assignedVocalPart: assignments
              .map((row) => row.skillName)
              .toSet()
              .join(', '),
        ),
        participation: participation,
        assignments: assignments,
        rehearsals: rehearsals,
        specialRequirements: specialRequirements,
        programName: programName,
      );
}

class MemberRehearsalDetail {
  final RehearsalSession rehearsal;
  final List<RehearsalSong> songs;
  final String? myAttendanceStatus;
  const MemberRehearsalDetail({
    required this.rehearsal,
    required this.songs,
    this.myAttendanceStatus,
  });
  factory MemberRehearsalDetail.fromJson(Map<String, dynamic> json) {
    final start = DateTime.parse(json['startTime'] as String).toLocal();
    final end = DateTime.parse(json['endTime'] as String).toLocal();
    final songs =
        (json['songs'] as List)
            .map(
              (row) =>
                  RehearsalSong.fromJson(Map<String, dynamic>.from(row as Map)),
            )
            .toList()
          ..sort((a, b) => a.displayOrder.compareTo(b.displayOrder));
    final attendance = json['myAttendanceStatus'] as String?;
    return MemberRehearsalDetail(
      rehearsal: RehearsalSession(
        id: json['id'] as String,
        title: json['isJoint'] == true ? 'Buổi tập chung' : 'Buổi tập hát',
        note: json['note'] as String?,
        date: start,
        endTime: end,
        timeRange:
            '${DateFormat('HH:mm').format(start)} – ${DateFormat('HH:mm').format(end)}',
        location: json['locationName'] as String? ?? 'Chưa cập nhật địa điểm',
        contentSummary: songs.map((s) => s.title).join(', '),
        attendanceStatus: attendanceLabel(attendance),
      ),
      songs: songs,
      myAttendanceStatus: attendance,
    );
  }
  static String attendanceLabel(String? status) => switch (status) {
    'Present' => 'Có mặt',
    'Absent' => 'Vắng mặt',
    'Late' => 'Đi muộn',
    'Excused' => 'Vắng có phép',
    null => 'Chưa có thông tin điểm danh',
    _ => 'Chưa xác định trạng thái điểm danh',
  };
}

class RehearsalRecording {
  final String id;
  final String rehearsalId;
  final String? songId;
  final String? songTitle;
  final String? title;
  final String fileName;
  final int fileSizeBytes;
  final int? durationSeconds;
  final String audioUrl;
  final DateTime createdAt;

  const RehearsalRecording({
    required this.id,
    required this.rehearsalId,
    this.songId,
    this.songTitle,
    this.title,
    required this.fileName,
    required this.fileSizeBytes,
    this.durationSeconds,
    required this.audioUrl,
    required this.createdAt,
  });

  factory RehearsalRecording.fromJson(Map<String, dynamic> json) {
    final duration = json['durationSeconds'];
    return RehearsalRecording(
      id: json['id'] as String,
      rehearsalId: json['rehearsalId'] as String,
      songId: json['songId'] as String?,
      songTitle: json['songTitle'] as String?,
      title: json['title'] as String?,
      fileName: json['fileName'] as String? ?? '',
      fileSizeBytes: (json['fileSizeBytes'] as num?)?.toInt() ?? 0,
      durationSeconds: (duration as num?)?.toInt(),
      audioUrl: json['audioUrl'] as String? ?? '',
      createdAt: DateTime.parse(json['createdAt'] as String).toLocal(),
    );
  }
}
