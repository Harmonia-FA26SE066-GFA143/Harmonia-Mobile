import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/widgets/app_page_header.dart';
import '../../../app/widgets/member_choir_visuals.dart';
import '../../staff_workspace/data/staff_operations_api.dart';
import '../../staff_workspace/presentation/staff_practice_screen.dart'
    show practiceScoreIssueLabel;
import '../data/practice_models.dart';

class PracticeTrialResultScreen extends StatefulWidget {
  const PracticeTrialResultScreen({
    super.key,
    required this.assignment,
    required this.score,
    required this.filePath,
  });

  final PracticeAssignment assignment;
  final AudioScore score;
  final String filePath;

  @override
  State<PracticeTrialResultScreen> createState() =>
      _PracticeTrialResultScreenState();
}

class _PracticeTrialResultScreenState extends State<PracticeTrialResultScreen>
    with WidgetsBindingObserver {
  AudioPlayer? _player;
  StreamSubscription<Duration>? _position;
  StreamSubscription<void>? _complete;
  AudioScoreIssue? _playing;
  bool _busy = false;
  bool _active = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    if (!_active && _playing != null) unawaited(_stop());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _position?.cancel();
    _complete?.cancel();
    _player?.dispose();
    super.dispose();
  }

  Future<void> _stop() async {
    if (_playing == null) return;
    setState(() => _playing = null);
    try {
      await _player?.stop();
    } catch (_) {
      // The route can be closing while the player stops.
    }
  }

  Future<void> _preview(AudioScoreIssue issue) async {
    if (_busy || !_active) return;
    setState(() => _busy = true);
    try {
      final same = _playing == issue;
      await _stop();
      if (same || !mounted || !_active) return;
      final player = _player ??= AudioPlayer();
      _position ??= player.onPositionChanged.listen((position) {
        final end = _playing?.end;
        if (end != null && position.inMilliseconds >= end * 1000) {
          unawaited(_stop());
        }
      });
      _complete ??= player.onPlayerComplete.listen((_) {
        if (mounted) setState(() => _playing = null);
      });
      await player.play(
        DeviceFileSource(widget.filePath),
        position: Duration(milliseconds: (issue.start * 1000).round()),
      );
      if (!mounted) return;
      if (!_active) {
        await player.stop();
        return;
      }
      setState(() => _playing = issue);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Không nghe được đoạn bản thu này.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _time(double seconds) {
    final whole = seconds.floor();
    return '${(whole ~/ 60).toString().padLeft(2, '0')}:'
        '${(whole % 60).toString().padLeft(2, '0')}';
  }

  Widget _panel(Widget child) => Card(
    margin: EdgeInsets.zero,
    child: Padding(padding: const EdgeInsets.all(16), child: child),
  );

  @override
  Widget build(BuildContext context) {
    final score = widget.score;
    final issues = score.issues
        .where(
          (issue) =>
              practiceScoreIssueLabel(issue.kind) != null &&
              issue.start.isFinite &&
              issue.end.isFinite &&
              issue.start >= 0 &&
              issue.end > issue.start,
        )
        .take(2);
    final passage = widget.assignment.passage;
    final wine = MemberChoirStyle.wine;
    final ratio = score.score.clamp(0, 100) / 100;
    return Theme(
      data: MemberChoirStyle.theme(context),
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: const AppPageHeader(
          gradient: MemberChoirStyle.header,
          titleFontFamily: MemberChoirStyle.displayFont,
          roundedBottom: true,
          title: Text('Kết quả chấm thử MIDI'),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              widget.assignment.songTitle,
              style: AppTypography.titleLarge.copyWith(
                fontFamily: MemberChoirStyle.displayFont,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              [
                score.isInstrument ? 'Nhạc cụ' : 'Giọng hát',
                if (passage != null) 'Đoạn được chấm: ${passage.label}',
              ].join(' · '),
            ),
            const SizedBox(height: 16),
            _panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  Row(
                    spacing: 16,
                    children: [
                      SizedBox.square(
                        dimension: 54,
                        child: CircularProgressIndicator(
                          value: ratio,
                          color: wine,
                          backgroundColor: MemberChoirStyle.border,
                          strokeWidth: 6,
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${score.score}/100',
                              style: AppTypography.headlineSmall.copyWith(
                                color: wine,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const Text('Điểm tham khảo'),
                          ],
                        ),
                      ),
                    ],
                  ),
                  LinearProgressIndicator(
                    value: ratio,
                    minHeight: 6,
                    color: wine,
                    backgroundColor: MemberChoirStyle.border,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  Text('Chi tiết các chỉ số', style: AppTypography.titleMedium),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 6,
                    children: [
                      if (score.isInstrument && score.chord != null)
                        _metric('Hợp âm', '${score.chord}/100'),
                      if (!score.isInstrument && score.pitch != null)
                        _metric('Cao độ', '${score.pitch}/100'),
                      _metric('Nhịp', '${score.rhythm}/100'),
                      _metric('Độ phủ', '${score.coverage}%'),
                    ],
                  ),
                  if (!score.isInstrument && score.track?.isNotEmpty == true)
                    Text('Bè được chấm: ${score.track}'),
                  if (!score.isInstrument &&
                      score.matchedTrack?.isNotEmpty == true &&
                      score.track?.isNotEmpty == true)
                    Text(
                      'Có vẻ bạn đang hát theo bè ${score.matchedTrack} thay vì bè ${score.track}.',
                    ),
                ],
              ),
            ),
            if (issues.isNotEmpty) ...[
              const SizedBox(height: 14),
              _panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Đoạn cần luyện lại',
                      style: AppTypography.titleMedium,
                    ),
                    for (final issue in issues)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          _playing == issue
                              ? Icons.stop_rounded
                              : Icons.play_arrow_rounded,
                          color: wine,
                        ),
                        title: Text(
                          '${_time(issue.start)} – ${_time(issue.end)}',
                        ),
                        subtitle: Text(practiceScoreIssueLabel(issue.kind)!),
                        onTap: _busy ? null : () => _preview(issue),
                      ),
                  ],
                ),
              ),
            ],
            if (score.comment?.trim() case final comment?
                when comment.isNotEmpty) ...[
              const SizedBox(height: 14),
              _panel(Text(comment)),
            ],
          ],
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              const Text(
                'Kết quả chấm thử không được lưu.',
                textAlign: TextAlign.center,
              ),
              Row(
                spacing: 10,
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Về bài tập'),
                    ),
                  ),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => Navigator.pop(context, true),
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Chấm lại'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _metric(String label, String value) => Expanded(
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: MemberChoirStyle.paper,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text(label, style: AppTypography.labelSmall),
            Text(
              value,
              style: AppTypography.labelLarge.copyWith(
                color: MemberChoirStyle.wine,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
