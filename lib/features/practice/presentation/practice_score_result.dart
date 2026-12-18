import 'package:flutter/material.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../staff_workspace/data/staff_operations_api.dart';

/// Displays the same advisory score, warnings and timed issues as Web.
class PracticeScoreResult extends StatelessWidget {
  const PracticeScoreResult({
    super.key,
    required this.score,
    this.playingIssue,
    this.onPreview,
  });

  final AudioScore score;
  final AudioScoreIssue? playingIssue;
  final ValueChanged<AudioScoreIssue>? onPreview;

  static String _decimal(double amount) => amount
      .toStringAsFixed(1)
      .replaceFirst(RegExp(r'\.0$'), '')
      .replaceAll('.', ',');

  static String _time(int seconds) =>
      '${(seconds ~/ 60).toString().padLeft(2, '0')}:'
      '${(seconds % 60).toString().padLeft(2, '0')}';

  static String? _partName(String? name) {
    final value = name?.trim();
    if (value == null ||
        value.isEmpty ||
        RegExp(
          r'^(p|part|track)\s*\d+$',
          caseSensitive: false,
        ).hasMatch(value)) {
      return null;
    }
    return value;
  }

  static String? _issueDescription(AudioScoreIssue issue) {
    final amount = issue.amount;
    return switch (issue.kind) {
      'Flat' => 'Thấp ${_decimal(amount)} nửa cung',
      'Sharp' => 'Cao ${_decimal(amount)} nửa cung',
      'Rushing' => 'Nhanh ${amount.round()}%',
      'Dragging' => 'Chậm ${amount.round()}%',
      'WrongChord' => 'Sai ${amount.round()}% hợp âm',
      'Stopped' => 'Dừng ${_decimal(amount)} giây',
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final track = _partName(score.track);
    final matchedTrack = score.matchedTrack?.trim();
    final keyShift = score.issues
        .where((issue) => issue.kind == 'KeyShift' && issue.amount.isFinite)
        .firstOrNull
        ?.amount;
    final lowCoverage = score.coverage < 30;
    final warnings = [
      if (lowCoverage)
        'Bản thu chỉ khớp ${score.coverage}% phần được chấm nên điểm thấp. Hãy nghe trực tiếp.',
      if (!score.isInstrument && score.isTrackVoicePartUnknown) 'Chưa xác định được bè trong bản nhạc, nên điểm có thể không theo đúng bè của ca viên.',
      if (!score.isInstrument && matchedTrack?.isNotEmpty == true)
        'Có vẻ bản thu đang hát theo bè ${_partName(matchedTrack) ?? 'khác'}, thay vì bè ${track ?? score.track ?? 'được giao'}.',
      if (keyShift != null && keyShift != 0)
        'Cả bản thu ${keyShift > 0 ? 'cao' : 'thấp'} hơn bản mẫu ${_decimal(keyShift.abs())} nửa cung. Điểm không bị trừ vì lệch tông.',
    ];
    final stretches = score.issues.where(
      (issue) =>
          issue.kind != 'KeyShift' &&
          issue.kind != 'WrongPart' &&
          issue.start.isFinite &&
          issue.end.isFinite &&
          issue.amount.isFinite &&
          issue.start >= 0 &&
          issue.end > issue.start,
    );
    final comment = score.comment?.trim() ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Text('Điểm tham khảo', style: AppTypography.labelLarge),
        Text(
          '${score.score}/100',
          style:
              (lowCoverage
                      ? AppTypography.titleMedium
                      : AppTypography.headlineSmall)
                  .copyWith(
                    color: lowCoverage
                        ? Theme.of(context).colorScheme.onSurfaceVariant
                        : Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.bold,
                  ),
        ),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          children: [
            if (score.isInstrument && score.chord != null)
              Text('Hợp âm ${score.chord}/100'),
            if (!score.isInstrument && score.pitch != null)
              Text('Cao độ ${score.pitch}/100'),
            Text('Nhịp ${score.rhythm}/100'),
            Text(
              score.isInstrument
                  ? 'Chơi được ${score.coverage}% bản mẫu'
                  : 'Hát được ${score.coverage}% giai điệu',
            ),
            if (!score.isInstrument && track != null) Text('Bè $track'),
          ],
        ),
        for (final warning in warnings)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.statusWarningSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  color: AppColors.statusWarning,
                ),
                Expanded(child: Text(warning)),
              ],
            ),
          ),
        if (stretches.isNotEmpty) ...[
          const Divider(),
          Text('Đoạn lệch so với bản mẫu', style: AppTypography.titleMedium),
          for (final issue in stretches)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: onPreview == null
                  ? null
                  : Icon(
                      playingIssue == issue
                          ? Icons.stop_rounded
                          : Icons.play_arrow_rounded,
                    ),
              title: Text(
                '${_time(issue.start.floor())} – ${_time(issue.end.ceil())}',
              ),
              subtitle: switch (_issueDescription(issue)) {
                final String description => Text(description),
                null => null,
              },
              onTap: onPreview == null ? null : () => onPreview!(issue),
            ),
        ],
        const Divider(),
        if (comment.isNotEmpty) ...[
          Text('Nhận xét của AI', style: AppTypography.titleMedium),
          Text(comment),
        ] else
          Text(switch (score.commentError) {
            'AI_QUOTA_EXCEEDED' =>
              'Lần này không có nhận xét AI: đã hết lượt dùng AI.',
            final String code when code.isNotEmpty => 'Lần này không có nhận xét AI: AI đang gián đoạn, vui lòng thử lại sau.',
            _ => 'Lần này không có nhận xét AI.',
          }, style: AppTypography.bodySmall),
      ],
    );
  }
}
