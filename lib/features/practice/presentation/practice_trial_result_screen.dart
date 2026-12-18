import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/widgets/app_page_header.dart';
import '../../../app/widgets/member_choir_visuals.dart';
import '../../staff_workspace/data/staff_operations_api.dart';
import 'practice_score_result.dart';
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

  Widget _panel(Widget child) => Card(
    margin: EdgeInsets.zero,
    child: Padding(padding: const EdgeInsets.all(16), child: child),
  );

  @override
  Widget build(BuildContext context) {
    final score = widget.score;
    final passage = widget.assignment.passage;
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
              PracticeScoreResult(
                score: score,
                playingIssue: _playing,
                onPreview: _busy ? null : _preview,
              ),
            ),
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
}
