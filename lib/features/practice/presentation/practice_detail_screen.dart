import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart' hide MaterialType;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/widgets/app_page_header.dart';
import '../../../app/widgets/harmonia_blocking_progress.dart';
import '../../../app/widgets/harmonia_svg_art.dart';
import '../../../app/widgets/member_choir_visuals.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/di/core_providers.dart';
import '../../../core/errors/app_exceptions.dart';
import '../../../core/errors/error_messages.dart';
import '../../music/data/music_dto.dart' show MaterialType;
import '../../music/data/music_file_loader.dart';
import '../../music/data/music_repository.dart';
import '../../music/presentation/interactive_score_screen.dart';
import '../../staff_workspace/data/staff_documents.dart';
import '../../staff_workspace/data/staff_operations_api.dart';
import '../data/practice_audio_format.dart';
import '../data/practice_models.dart';
import '../data/practice_repository.dart';
import 'practice_materials_panel.dart';
import 'practice_trial_result_screen.dart';

class PracticeDetailScreen extends ConsumerStatefulWidget {
  final String assignmentId;

  const PracticeDetailScreen({super.key, required this.assignmentId});

  @override
  ConsumerState<PracticeDetailScreen> createState() =>
      _PracticeDetailScreenState();
}

class _PracticeRecordingDraft {
  final String filePath;
  final String? sourceName;
  final int number;
  final int durationSeconds;
  final DateTime recordedAt;
  final bool isSilent;
  final List<double> levels;

  const _PracticeRecordingDraft({
    required this.filePath,
    this.sourceName,
    required this.number,
    required this.durationSeconds,
    required this.recordedAt,
    required this.isSilent,
    required this.levels,
  });
}

class _PracticeDetailScreenState extends ConsumerState<PracticeDetailScreen>
    with WidgetsBindingObserver {
  static const _minRecordingSeconds = 5;
  static const _audioExtensions = ['mp3', 'm4a', 'wav'];
  static const _maxAudioBytes = PracticeAudioFormat.maxRecordingBytes;
  static const _shortRecordingMessage =
      'Bản thu phải dài ít nhất $_minRecordingSeconds giây. Vui lòng thu âm lại.';

  final AudioRecorder _audioRecorder = AudioRecorder();
  late final AudioPlayer _audioPlayer;
  AudioPlayer? _backingPlayer;

  bool _isRecording = false;
  bool _isPlayingDraft = false;
  bool _isSubmitting = false;
  String? _scoringDraftPath;
  bool get _isScoring => _scoringDraftPath != null;
  bool _isProcessingAction = false;
  bool _isAppActive = true;
  bool _confirmingExit = false;
  bool _confirmingSubmission = false;
  bool _isImportingDraft = false;

  double _currentAmplitudeDb = -160.0;
  double _maxRecordedAmplitudeDb = -160.0;
  bool _amplitudeQueried = false;
  final _recordingLevels = <double>[];

  String? _recordedFilePath;
  PracticeAssignment? _draftAssignment;
  final List<_PracticeRecordingDraft> _recordingDrafts = [];
  int _nextDraftNumber = 1;
  final _practiceScoreKey = GlobalKey();
  final _draftsKey = GlobalKey();
  String? _playingDraftPath;
  int _recordingSeconds = 0;
  final _recordingClock = Stopwatch();
  Timer? _recordTimer;
  StreamSubscription? _playerCompleteSubscription;

  @override
  void initState() {
    super.initState();
    AudioLogger.logLevel = AudioLogLevel.none;
    _audioPlayer = AudioPlayer();
    WidgetsBinding.instance.addObserver(this);
    _playerCompleteSubscription = _audioPlayer.onPlayerComplete.listen((_) {
      if (mounted) {
        setState(() {
          _isPlayingDraft = false;
          _playingDraftPath = null;
        });
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _recordTimer?.cancel();
    _playerCompleteSubscription?.cancel();
    _audioPlayer.dispose();
    _backingPlayer?.dispose();
    _audioRecorder.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isAppActive = state == AppLifecycleState.resumed;
    if (!_isAppActive) {
      if (_isRecording) unawaited(_stopRecording());
      if (_isPlayingDraft && _playingDraftPath != null) {
        unawaited(_togglePlayDraft(_playingDraftPath!));
      }
    }
  }

  String _submissionPermissionMessage(
    PracticeAssignment? assignment, {
    bool unavailable = false,
  }) {
    if (unavailable || assignment?.canSubmit == null) {
      return 'Chưa xác minh được quyền nộp bản thu. Vui lòng thử lại sau.';
    }
    return ErrorMessages.getMessage(
      assignment?.cannotSubmitReason ?? '',
      fallback: 'Hiện bạn chưa được phép nộp bản thu cho bài tập này.',
    );
  }

  bool _ensureCanSubmit() {
    final detail = ref.read(practiceDetailProvider(widget.assignmentId));
    final assignment = detail.asData?.value;
    final unavailable =
        detail.isLoading || detail.hasError || assignment == null;
    if (!unavailable && assignment.canSubmit == true) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _submissionPermissionMessage(assignment, unavailable: unavailable),
        ),
        backgroundColor: AppColors.statusWarning,
      ),
    );
    return false;
  }

  Future<AudioPlayer?> _prepareRecordingAudio(
    PracticeAssignment assignment,
    bool Function() canContinue,
  ) async {
    final songId = assignment.songId;
    if (songId == null || songId.isEmpty) return null;
    final repository = ref.read(musicRepositoryProvider);
    for (final attachment in assignment.materials) {
      if (attachment.type != MaterialType.sampleAudio &&
          attachment.type != MaterialType.rehearsalMaterial) {
        continue;
      }
      final material = await repository.getMyMaterial(attachment.id, songId);
      if (!canContinue()) return null;
      if (material == null) continue;
      final extension = material.fileName.split('.').last.toLowerCase();
      final String url;
      if (extension == 'mid' || extension == 'midi') {
        final playback = await repository.getMaterialPlayback(material.id);
        if (!canContinue()) return null;
        if (playback.status != 'Ready') continue;
        url = playback.audioUrl;
      } else if (const {
        'mp3',
        'm4a',
        'wav',
        'aac',
        'ogg',
      }.contains(extension)) {
        url = material.fileUrl;
      } else {
        continue;
      }
      final uri = MusicFileLoader.validatedUrl(url);
      final player = _backingPlayer ??= AudioPlayer();
      await player.setAudioContext(
        AudioContext(
          // The microphone keeps Android audio focus while the guide plays.
          android: const AudioContextAndroid(
            audioFocus: AndroidAudioFocus.none,
          ),
          iOS: AudioContextIOS(
            category: AVAudioSessionCategory.playAndRecord,
            options: const {AVAudioSessionOptions.defaultToSpeaker},
          ),
        ),
      );
      if (!canContinue()) return null;
      await player.setSource(UrlSource(uri.toString()));
      return canContinue() ? player : null;
    }
    return null;
  }

  void _showRecordingAudioError() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Không phát được audio đi kèm. Bạn vẫn có thể thu âm.'),
        backgroundColor: AppColors.statusWarning,
      ),
    );
  }

  Future<void> _startRecording() async {
    if (_isSubmitting || _isRecording || _isProcessingAction || !_isAppActive) {
      return;
    }
    if (!_ensureCanSubmit()) return;
    final assignment = ref
        .read(practiceDetailProvider(widget.assignmentId))
        .asData
        ?.value;
    if (assignment == null) return;
    final session = ref.read(sessionManagerProvider.notifier);
    final epoch = session.sessionEpoch;
    bool canContinue() =>
        mounted && _isAppActive && session.sessionEpoch == epoch;
    setState(() => _isProcessingAction = true);

    try {
      // 1. Request microphone permission
      final micStatus = await Permission.microphone.request();
      if (!canContinue()) return;
      if (!micStatus.isGranted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Ứng dụng cần quyền Micro để thực hiện thu âm bài tập.',
              ),
              backgroundColor: AppColors.statusWarning,
            ),
          );
        }
        return;
      }

      if (!await _audioRecorder.hasPermission()) {
        return;
      }
      if (!canContinue()) return;

      // 2. Stop player if previewing previous draft
      if (_isPlayingDraft) {
        await _audioPlayer.stop();
        if (mounted) setState(() => _isPlayingDraft = false);
      }
      if (!canContinue()) return;

      AudioPlayer? backingPlayer;
      try {
        backingPlayer = await _prepareRecordingAudio(assignment, canContinue);
      } catch (_) {
        if (canContinue()) _showRecordingAudioError();
      }
      if (!canContinue()) return;

      // 3. Prepare temporary recording file
      final tempDir = await getTemporaryDirectory();
      if (!canContinue()) return;
      // Permission or assignment state may change while native dialogs are open.
      if (!_ensureCanSubmit()) return;
      final filePath =
          '${tempDir.path}/harmonia_practice_${widget.assignmentId}_${DateTime.now().millisecondsSinceEpoch}.wav';

      await _audioRecorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
          androidConfig: AndroidRecordConfig(
            useLegacy: false,
            audioSource: AndroidAudioSource.mic,
          ),
          iosConfig: IosRecordConfig(),
        ),
        path: filePath,
      );

      if (!canContinue()) {
        await _audioRecorder.stop();
        return;
      }
      _recordingClock
        ..reset()
        ..start();
      setState(() {
        _isRecording = true;
        _recordingSeconds = 0;
        _isPlayingDraft = false;
        _recordedFilePath = filePath;
        _draftAssignment = assignment;
        _currentAmplitudeDb = -160.0;
        _maxRecordedAmplitudeDb = -160.0;
        _amplitudeQueried = false;
        _recordingLevels.clear();
      });

      _recordTimer?.cancel();
      _recordTimer = Timer.periodic(const Duration(milliseconds: 250), (
        timer,
      ) async {
        if (mounted && _recordingClock.isRunning) {
          try {
            final amp = await _audioRecorder.getAmplitude();
            if (mounted && timer.isActive) {
              setState(() {
                _recordingSeconds = _recordingClock.elapsed.inSeconds;
                _currentAmplitudeDb = amp.current;
                _amplitudeQueried = true;
                if (amp.current.isFinite) {
                  _recordingLevels.add(
                    ((amp.current + 60) / 60).clamp(0.0, 1.0),
                  );
                }
                if (amp.max > _maxRecordedAmplitudeDb) {
                  _maxRecordedAmplitudeDb = amp.max;
                }
              });
            }
          } catch (_) {
            if (mounted && timer.isActive) {
              setState(() {
                _recordingSeconds = _recordingClock.elapsed.inSeconds;
              });
            }
          }
        }
      });
      if (backingPlayer != null) {
        try {
          await backingPlayer.resume();
          if (!canContinue() && mounted) {
            await backingPlayer.stop();
          }
        } catch (_) {
          if (canContinue()) _showRecordingAudioError();
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Không thể bắt đầu thu âm. Vui lòng thử lại.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessingAction = false);
      if (mounted && !canContinue() && _isRecording) {
        unawaited(_stopRecording());
      }
    }
  }

  Future<void> _stopRecording() async {
    if (_isSubmitting || !_isRecording || _isProcessingAction) return;
    _isProcessingAction = true;
    _recordTimer?.cancel();
    _recordingClock.stop();
    final actualSeconds = _recordingClock.elapsed.inSeconds;
    final isTooShort = actualSeconds < _minRecordingSeconds;

    try {
      String? path;
      try {
        path = await _audioRecorder.stop();
      } finally {
        final player = _backingPlayer;
        if (player != null && player.state == PlayerState.playing) {
          try {
            await player.stop();
          } catch (_) {
            // The microphone has already stopped.
          }
        }
      }
      final finalPath = path ?? _recordedFilePath;
      final fileExists = finalPath != null && File(finalPath).existsSync();
      if (fileExists && isTooShort) {
        try {
          await File(finalPath).delete();
        } on FileSystemException {
          // The rejected recording stays in the system temporary directory.
        }
      }

      final isSilent = _amplitudeQueried && _maxRecordedAmplitudeDb < -50.0;

      if (!mounted) return;
      setState(() {
        _isRecording = false;
        if (fileExists && !isTooShort) {
          _recordingDrafts.insert(
            0,
            _PracticeRecordingDraft(
              filePath: finalPath,
              number: _nextDraftNumber++,
              durationSeconds: actualSeconds,
              recordedAt: DateTime.now(),
              isSilent: isSilent,
              levels: _draftLevels(),
            ),
          );
        }
        _recordingSeconds = 0;
        _recordedFilePath = null;
      });
      if (isTooShort) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(_shortRecordingMessage),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isRecording = false;
        });
      }
    } finally {
      _isProcessingAction = false;
    }
  }

  Future<void> _togglePlayDraft(String filePath) async {
    if (_isSubmitting || _isRecording || _isProcessingAction) return;
    if (!File(filePath).existsSync()) return;

    _isProcessingAction = true;
    try {
      if (_isPlayingDraft && _playingDraftPath == filePath) {
        await _audioPlayer.pause();
        if (mounted) {
          setState(() {
            _isPlayingDraft = false;
          });
        }
      } else {
        if (_playingDraftPath == filePath &&
            _audioPlayer.state == PlayerState.paused) {
          await _audioPlayer.resume();
        } else {
          if (_isPlayingDraft) await _audioPlayer.stop();
          await _audioPlayer.play(DeviceFileSource(filePath));
        }
        if (!mounted) return;
        if (!_isAppActive) {
          await _audioPlayer.pause();
          return;
        }
        setState(() {
          _isPlayingDraft = true;
          _playingDraftPath = filePath;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isPlayingDraft = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Không thể nghe lại bản thu. Bản nháp vẫn được giữ lại.',
            ),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      _isProcessingAction = false;
    }
  }

  Future<void> _discardDraft(String filePath) async {
    if (_isSubmitting || _isRecording || _isProcessingAction) return;
    _isProcessingAction = true;

    try {
      if (_isPlayingDraft && _playingDraftPath == filePath) {
        await _audioPlayer.stop();
        if (mounted) {
          setState(() {
            _isPlayingDraft = false;
            _playingDraftPath = null;
          });
        }
      }
      final file = File(filePath);
      if (await file.exists()) await file.delete();
      if (!mounted) return;
      setState(() {
        _recordingDrafts.removeWhere((draft) => draft.filePath == filePath);
        if (_playingDraftPath == filePath) {
          _isPlayingDraft = false;
          _playingDraftPath = null;
        }
      });
    } catch (_) {
    } finally {
      _isProcessingAction = false;
    }
  }

  String _formatTime(int seconds) {
    final mins = (seconds ~/ 60).toString().padLeft(2, '0');
    final secs = (seconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  List<double> _draftLevels() {
    final count = _recordingLevels.length;
    if (count <= 40) return List.of(_recordingLevels);
    return List.generate(40, (index) {
      final from = index * count ~/ 40;
      final to = (index + 1) * count ~/ 40;
      return _recordingLevels
          .getRange(from, to)
          .reduce((first, second) => first > second ? first : second);
    });
  }

  Future<void> _confirmExit() async {
    if (_confirmingExit || _isSubmitting || _isProcessingAction) return;
    _confirmingExit = true;
    try {
      if (_isRecording) await _stopRecording();
      if (!mounted) return;
      if (_recordingDrafts.isEmpty) {
        Navigator.of(context).pop();
        return;
      }
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Bỏ các bản thu nháp?'),
          content: const Text(
            'Các bản thu chưa nộp sẽ bị xoá nếu bạn rời màn hình.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Ở lại'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Bỏ bản thu'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
      for (final draft in List.of(_recordingDrafts)) {
        final file = File(draft.filePath);
        if (await file.exists()) await file.delete();
      }
      if (mounted) {
        setState(() => _recordingDrafts.clear());
        Navigator.of(context).pop();
      }
    } finally {
      _confirmingExit = false;
    }
  }

  Future<void> _scoreDraft(String path) async {
    if (_isSubmitting || _isRecording || _isProcessingAction) {
      return;
    }
    final api = ref.read(staffOperationsApiProvider);
    final session = ref.read(sessionManagerProvider.notifier);
    final epoch = session.sessionEpoch;
    setState(() {
      _scoringDraftPath = path;
      _isProcessingAction = true;
    });
    try {
      final file = File(path);
      final size = await file.length();
      if (size == 0 ||
          size > _maxAudioBytes ||
          PracticeAudioFormat.fromFile(file) == null) {
        throw const AppException(
          code: 'PRACTICE_DRAFT_INVALID',
          message: 'Hãy chọn bản thu MP3, M4A hoặc WAV hợp lệ, tối đa 100 MB.',
        );
      }
      if (!mounted || session.sessionEpoch != epoch) return;
      final assignment =
          ref.read(practiceDetailProvider(widget.assignmentId)).asData?.value ??
          _draftAssignment;
      if (assignment == null) return;
      if (_isPlayingDraft) {
        await _audioPlayer.stop();
        if (!mounted) return;
        setState(() {
          _isPlayingDraft = false;
          _playingDraftPath = null;
        });
      }
      while (mounted && session.sessionEpoch == epoch) {
        setState(() => _scoringDraftPath = path);
        final score = await api.scoreDraft(widget.assignmentId, path);
        if (!mounted || session.sessionEpoch != epoch) return;
        setState(() => _scoringDraftPath = null);
        final retry = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => PracticeTrialResultScreen(
              assignment: assignment,
              score: score,
              filePath: path,
            ),
          ),
        );
        if (retry != true) break;
      }
    } catch (error) {
      if (mounted && session.sessionEpoch == epoch) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              ErrorMessages.forException(
                error,
                defaultMessage: 'Không thể chấm thử bản thu. Vui lòng thử lại.',
              ),
            ),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _scoringDraftPath = null;
          _isProcessingAction = false;
        });
      }
    }
  }

  Future<void> _importSubmissionDraft() async {
    if (_isSubmitting ||
        _isRecording ||
        _isProcessingAction ||
        !_ensureCanSubmit()) {
      return;
    }
    final session = ref.read(sessionManagerProvider.notifier);
    final epoch = session.sessionEpoch;
    bool current() => mounted && session.sessionEpoch == epoch;
    setState(() {
      _isProcessingAction = true;
      _isImportingDraft = true;
    });
    StaffDocument? pending;
    AudioPlayer? probe;
    try {
      final document = await StaffDocuments.pick(
        _audioExtensions,
        practiceRecording: true,
      );
      pending = document;
      if (document == null || !current()) return;
      final file = File(document.path);
      final format = PracticeAudioFormat.fromFile(file);
      final size = await file.length();
      if (format == null || size == 0 || size > _maxAudioBytes) {
        throw const AppException(
          code: 'PRACTICE_DRAFT_INVALID',
          message: 'Chọn tệp MP3, M4A hoặc WAV hợp lệ, tối đa 100 MB.',
        );
      }
      if (!current()) return;
      probe = AudioPlayer();
      await probe.setSource(
        DeviceFileSource(file.path, mimeType: format.contentType),
      );
      final duration = await probe.getDuration();
      if (!current()) return;
      if (duration == null || duration <= Duration.zero) {
        throw const AppException(
          code: 'PRACTICE_DRAFT_DURATION_UNKNOWN',
          message: 'Không đọc được thời lượng của tệp âm thanh.',
        );
      }
      if (duration < const Duration(seconds: _minRecordingSeconds) ||
          duration > const Duration(hours: 1)) {
        throw const AppException(
          code: 'PRACTICE_DRAFT_DURATION_INVALID',
          message: 'Tệp âm thanh phải dài từ 5 giây đến 60 phút.',
        );
      }
      if (!_ensureCanSubmit()) return;
      final assignment = ref
          .read(practiceDetailProvider(widget.assignmentId))
          .asData
          ?.value;
      if (assignment == null) return;
      setState(() {
        _draftAssignment = assignment;
        _recordingDrafts.insert(
          0,
          _PracticeRecordingDraft(
            filePath: file.path,
            sourceName: document.name,
            number: _nextDraftNumber++,
            durationSeconds: duration.inSeconds,
            recordedAt: DateTime.now(),
            isSilent: false,
            levels: const [],
          ),
        );
      });
      pending = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(_draftsKey));
    } catch (error) {
      if (mounted && session.sessionEpoch == epoch) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.error,
            content: Text(
              ErrorMessages.forException(
                error,
                defaultMessage:
                    'Không thể mở tệp âm thanh để nộp. Vui lòng chọn tệp khác.',
              ),
            ),
          ),
        );
      }
    } finally {
      try {
        await probe?.dispose();
      } catch (_) {
        // The draft belongs to the screen independently of the probe.
      }
      await pending?.dispose();
      if (mounted) {
        setState(() {
          _isProcessingAction = false;
          _isImportingDraft = false;
        });
      }
    }
  }

  Future<void> _confirmSubmission(
    _PracticeRecordingDraft draft,
    PracticeAssignment assignment,
  ) async {
    if (_confirmingSubmission ||
        _isSubmitting ||
        _isRecording ||
        _isProcessingAction ||
        !_ensureCanSubmit()) {
      return;
    }
    final session = ref.read(sessionManagerProvider.notifier);
    final epoch = session.sessionEpoch;
    _confirmingSubmission = true;
    try {
      final confirmed = await showModalBottomSheet<bool>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        backgroundColor: MemberChoirStyle.paper,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          side: BorderSide(color: AppColors.outline),
        ),
        builder: (sheetContext) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Nộp bản thu cho Ca trưởng',
                        style: AppTypography.titleLarge.copyWith(
                          color: MemberChoirStyle.wine,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Đóng xác nhận',
                      onPressed: () => Navigator.pop(sheetContext),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                Card(
                  margin: EdgeInsets.zero,
                  elevation: 0,
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: const BorderSide(color: AppColors.outline),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        Text(
                          assignment.songTitle,
                          style: AppTypography.titleMedium.copyWith(
                            fontFamily: MemberChoirStyle.displayFont,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'Bản thu ${draft.number} · Thời lượng: ${_formatTime(draft.durationSeconds)} · '
                          '${DateFormat('dd/MM HH:mm').format(draft.recordedAt)}',
                        ),
                        if (draft.sourceName case final name?)
                          Text(
                            name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        StreamBuilder(
                          stream: _audioPlayer.onPlayerStateChanged,
                          builder: (_, _) {
                            final playing =
                                _audioPlayer.state == PlayerState.playing &&
                                _playingDraftPath == draft.filePath;
                            return Row(
                              spacing: 8,
                              children: [
                                IconButton.filled(
                                  tooltip: playing
                                      ? 'Tạm dừng nghe thử'
                                      : 'Nghe bản sắp nộp',
                                  onPressed: () =>
                                      _togglePlayDraft(draft.filePath),
                                  icon: Icon(
                                    playing
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                  ),
                                ),
                                if (draft.levels.isNotEmpty)
                                  CustomPaint(
                                    size: const Size(40, 20),
                                    painter: _RecordingLevelPainter(
                                      draft.levels,
                                      progress: 1,
                                    ),
                                  ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _formatTime(draft.durationSeconds),
                                        style: AppTypography.labelLarge,
                                      ),
                                      const Text('Nghe lại trước khi gửi'),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: AppColors.muted,
                    ),
                    Expanded(
                      child: Text(
                        'Ca trưởng sẽ nghe bản thu này và gửi nhận xét.',
                      ),
                    ),
                  ],
                ),
                MemberChoirStyle.pairedActions(
                  cancel: OutlinedButton(
                    style: MemberChoirStyle.cancelButtonStyle.copyWith(
                      foregroundColor: const WidgetStatePropertyAll(
                        MemberChoirStyle.ink,
                      ),
                      textStyle: WidgetStatePropertyAll(
                        AppTypography.labelLarge.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('Quay lại'),
                  ),
                  confirm: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: MemberChoirStyle.accent,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(
                        0,
                        MemberChoirStyle.dialogActionHeight,
                      ),
                    ),
                    onPressed: () {
                      if (!_isProcessingAction) {
                        Navigator.pop(sheetContext, true);
                      }
                    },
                    icon: const Icon(Icons.send_rounded, size: 18),
                    label: const Text('Nộp bản thu'),
                  ),
                ),
                Text(
                  'Sau khi nộp, bản thu chuyển sang Đang chờ duyệt.',
                  style: AppTypography.bodySmall.copyWith(
                    color: AppColors.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (confirmed == true && mounted && session.sessionEpoch == epoch) {
        await _submitRecording(draft);
      }
    } finally {
      _confirmingSubmission = false;
    }
  }

  Future<void> _submitRecording(_PracticeRecordingDraft draft) async {
    // 1. Chặn double-tap ngay lập tức trước bất kỳ await nào
    if (_isSubmitting || _isRecording || _isProcessingAction) return;
    if (!_ensureCanSubmit()) return;
    final session = ref.read(sessionManagerProvider.notifier);
    final epoch = session.sessionEpoch;
    setState(() {
      _isSubmitting = true;
    });

    // 2. Chụp filePath và duration riêng cho request này
    final submitFilePath = draft.filePath;
    final submitDuration = draft.durationSeconds;

    try {
      if (!File(submitFilePath).existsSync()) {
        if (mounted) {
          setState(() => _isSubmitting = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Không tìm thấy tệp bản thu âm hợp lệ. Vui lòng thu âm lại.',
              ),
              backgroundColor: AppColors.error,
            ),
          );
        }
        return;
      }

      final file = File(submitFilePath);
      final fileSize = await file.length();
      if (fileSize == 0) {
        if (mounted) {
          setState(() => _isSubmitting = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Tệp bản thu âm rỗng. Vui lòng thu âm lại.'),
              backgroundColor: AppColors.error,
            ),
          );
        }
        return;
      }

      if (PracticeAudioFormat.fromFile(file) == null) {
        if (mounted) {
          setState(() => _isSubmitting = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Định dạng tệp không được hỗ trợ. Chỉ chấp nhận .mp3, .m4a hoặc .wav.',
              ),
              backgroundColor: AppColors.error,
            ),
          );
        }
        return;
      }

      if (fileSize > _maxAudioBytes) {
        if (mounted) {
          setState(() => _isSubmitting = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Dung lượng tệp bản thu vượt quá giới hạn 100 MB.'),
              backgroundColor: AppColors.error,
            ),
          );
        }
        return;
      }

      if (submitDuration < _minRecordingSeconds || submitDuration > 3600) {
        if (mounted) {
          setState(() => _isSubmitting = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Thời lượng bản thu phải từ $_minRecordingSeconds giây đến 60 phút. Vui lòng thu âm lại.',
              ),
              backgroundColor: AppColors.error,
            ),
          );
        }
        return;
      }

      if (!mounted || session.sessionEpoch != epoch) return;
      // Refresh immediately before upload; a review or deadline policy may change.
      ref.invalidate(practiceDetailProvider(widget.assignmentId));
      await ref.read(practiceDetailProvider(widget.assignmentId).future);
      if (!mounted || session.sessionEpoch != epoch) return;
      if (!_ensureCanSubmit()) return;

      if (_isPlayingDraft) {
        await _audioPlayer.stop();
        if (mounted) {
          setState(() {
            _isPlayingDraft = false;
            _playingDraftPath = null;
          });
        }
      }

      if (!mounted || session.sessionEpoch != epoch) return;
      await ref
          .read(practiceListNotifierProvider.notifier)
          .submitAssignment(
            assignmentId: widget.assignmentId,
            audioPath: submitFilePath,
            durationSeconds: submitDuration,
          );

      if (!mounted || session.sessionEpoch != epoch) return;
      ref.invalidate(practiceSubmissionsNotifierProvider(widget.assignmentId));
      ref.invalidate(practiceDetailProvider(widget.assignmentId));
      ref.invalidate(mySubmissionsProvider(widget.assignmentId));
      ref.invalidate(practiceSubmissionsNotifierProvider(null));
      ref.invalidate(practiceCountsProvider);

      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _recordingDrafts.removeWhere((item) => item.filePath == submitFilePath);
      });
      try {
        final submittedFile = File(submitFilePath);
        if (submittedFile.existsSync()) submittedFile.deleteSync();
      } catch (_) {
        // The server submission is already successful; a local cleanup failure must not invite a duplicate upload.
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã nộp bản thu thành công!'),
          backgroundColor: AppColors.statusSuccess,
        ),
      );
    } catch (e) {
      if (!mounted || session.sessionEpoch != epoch) return;
      setState(() {
        _isSubmitting = false;
      });
      // Giữ nguyên bản nháp khi nộp thất bại
      final errorMsg = ErrorMessages.forException(
        e,
        defaultMessage:
            'Có lỗi xảy ra khi nộp bản thu. Bản nháp đã được giữ lại.',
      );
      if (e is AppException &&
          (e.code == 'PRACTICE_SUBMISSION_ALREADY_PASSED' ||
              e.code == 'PRACTICE_SUBMISSION_PAST_DUE')) {
        ref.invalidate(practiceDetailProvider(widget.assignmentId));
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(errorMsg), backgroundColor: AppColors.error),
      );
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Widget _buildRecordingDraftCard(
    _PracticeRecordingDraft draft,
    PracticeAssignment assignment, {
    required bool canSubmit,
  }) {
    final selected = _playingDraftPath == draft.filePath;
    final playing = _isPlayingDraft && selected;
    final scoring = _scoringDraftPath == draft.filePath;
    final locked = _isSubmitting || _isRecording || _isProcessingAction;
    final replaces =
        assignment.status == PracticeStatus.submitted ||
        assignment.status == PracticeStatus.needsRevision;
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: MemberChoirStyle.paper,
        border: Border.all(color: MemberChoirStyle.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Row(
              spacing: 8,
              children: [
                IconButton.filled(
                  tooltip: playing ? 'Tạm dừng bản thu' : 'Nghe bản thu',
                  onPressed: locked
                      ? null
                      : () => _togglePlayDraft(draft.filePath),
                  icon: Icon(
                    playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Bản thu ${draft.number}',
                        style: AppTypography.labelLarge,
                      ),
                      Text(
                        '${DateFormat('dd/MM HH:mm').format(draft.recordedAt)} · '
                        '${_formatTime(draft.durationSeconds)}',
                        style: AppTypography.bodySmall.copyWith(
                          color: AppColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (playing)
                  Text(
                    'Đang nghe',
                    style: AppTypography.labelSmall.copyWith(
                      color: MemberChoirStyle.wine,
                    ),
                  ),
                PopupMenuButton<String>(
                  tooltip: 'Tùy chọn bản thu',
                  enabled: !locked,
                  onSelected: (_) => _discardDraft(draft.filePath),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'delete', child: Text('Xóa bản thu')),
                  ],
                ),
              ],
            ),
            if (draft.sourceName case final name?)
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.bodySmall.copyWith(color: AppColors.muted),
              ),
            if (draft.levels.isNotEmpty || selected)
              StreamBuilder<Duration>(
                stream: selected ? _audioPlayer.onPositionChanged : null,
                builder: (_, position) {
                  final elapsed = selected
                      ? (position.data?.inSeconds ?? 0).clamp(
                          0,
                          draft.durationSeconds,
                        )
                      : 0;
                  return Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: draft.levels.isEmpty
                            ? LinearProgressIndicator(
                                value: elapsed / draft.durationSeconds,
                              )
                            : CustomPaint(
                                size: const Size.fromHeight(22),
                                painter: _RecordingLevelPainter(
                                  draft.levels,
                                  progress: elapsed / draft.durationSeconds,
                                ),
                              ),
                      ),
                      Text(
                        '${_formatTime(elapsed)} / ${_formatTime(draft.durationSeconds)}',
                        style: AppTypography.labelSmall,
                      ),
                    ],
                  );
                },
              ),
            if (draft.isSilent)
              Text(
                'Bản thu có thể không có tiếng hoặc âm lượng nhỏ.',
                style: AppTypography.bodySmall.copyWith(
                  color: AppColors.statusWarning,
                ),
              ),
            LayoutBuilder(
              builder: (_, constraints) {
                const buttonPadding = EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                );
                final buttonShape = RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                );
                final testButton = assignment.kind == PracticeKind.other
                    ? null
                    : OutlinedButton(
                        onPressed: locked
                            ? null
                            : () => _scoreDraft(draft.filePath),
                        style: OutlinedButton.styleFrom(
                          padding: buttonPadding,
                          shape: buttonShape,
                        ),
                        child: Text(
                          scoring ? 'Đang chấm thử…' : 'Chấm thử',
                          textAlign: TextAlign.center,
                        ),
                      );
                final submitButton = ElevatedButton(
                  onPressed: locked || !canSubmit
                      ? null
                      : () => _confirmSubmission(draft, assignment),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: MemberChoirStyle.accent,
                    foregroundColor: theme.colorScheme.onPrimary,
                    padding: buttonPadding,
                    shape: buttonShape,
                  ),
                  child: Text(
                    replaces ? 'Nộp bản mới' : 'Nộp bản thu này',
                    textAlign: TextAlign.center,
                  ),
                );
                if (testButton == null) return submitButton;
                if (constraints.maxWidth < 280 ||
                    MediaQuery.textScalerOf(context).scale(14) > 18) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [testButton, submitButton],
                  );
                }
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      Expanded(child: testButton),
                      Expanded(child: submitButton),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  void _reveal(GlobalKey key) {
    final target = key.currentContext;
    if (!mounted || target == null) return;
    unawaited(
      Scrollable.ensureVisible(
        target,
        alignment: .05,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 240),
        curve: Curves.easeOut,
      ),
    );
  }

  Future<void> _finishScoreRecording() async {
    final previousCount = _recordingDrafts.length;
    await _stopRecording();
    if (mounted && _isAppActive && _recordingDrafts.length > previousCount) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(_draftsKey));
    }
  }

  Widget _buildPracticeScore(String scoreId, String? submissionLock) {
    final canSubmit = submissionLock == null;
    final micWarning =
        _isRecording &&
        _amplitudeQueried &&
        _currentAmplitudeDb <= -50 &&
        _recordingSeconds >= 2;
    return Card(
      key: _practiceScoreKey,
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ListTile(
            leading: Icon(Icons.music_note_outlined),
            title: Text('Trình phát phổ'),
            subtitle: Text('Bản nhạc tương tác'),
          ),
          PracticeScorePlayer(
            key: ValueKey(scoreId),
            materialId: scoreId,
            controls: (
              clock: _isRecording ? _recordingClock : null,
              toggleRecording: _isSubmitting || _isProcessingAction
                  ? null
                  : _isRecording
                  ? _finishScoreRecording
                  : canSubmit
                  ? _startRecording
                  : null,
              blockPlayback: _isSubmitting || _isPlayingDraft || _isScoring,
            ),
          ),
          if (_isRecording || submissionLock != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Text(
                _isRecording
                    ? 'Đang thu âm • ${_formatTime(_recordingSeconds)}'
                    : submissionLock!,
                textAlign: TextAlign.center,
                style: AppTypography.bodySmall,
              ),
            ),
          if (micWarning)
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Text(
                'Micro đang không nhận âm thanh. Hãy kiểm tra lại micro!',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.error),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(practiceDetailProvider(widget.assignmentId));

    final screen = PopScope(
      canPop: !_isRecording && _recordingDrafts.isEmpty && !_isSubmitting,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_confirmExit());
      },
      child: detailAsync.when(
        // Keep the local draft accessible when a permission refresh fails.
        skipError: true,
        loading: () => Scaffold(
          backgroundColor: AppColors.background,
          appBar: const AppPageHeader(
            gradient: MemberChoirStyle.header,
            titleFontFamily: MemberChoirStyle.displayFont,
            roundedBottom: true,
            title: Text('Thu âm & Luyện tập'),
            showEmptyAccent: true,
          ),
          body: const Center(
            child: HarmoniaNeumeSpinner(color: AppColors.primary),
          ),
        ),
        error: (err, _) => Scaffold(
          backgroundColor: AppColors.background,
          appBar: const AppPageHeader(
            gradient: MemberChoirStyle.header,
            titleFontFamily: MemberChoirStyle.displayFont,
            roundedBottom: true,
            title: Text('Thu âm & Luyện tập'),
            showEmptyAccent: true,
          ),
          body: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: AppColors.statusDanger,
                  size: 48,
                ),
                const SizedBox(height: 12),
                Text(
                  ErrorMessages.forException(
                    err,
                    defaultMessage:
                        'Không thể tải chi tiết bài tập. Vui lòng thử lại.',
                  ),
                  style: AppTypography.bodyMedium,
                ),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Thử lại'),
                  onPressed: () =>
                      ref.refresh(practiceDetailProvider(widget.assignmentId)),
                ),
              ],
            ),
          ),
        ),
        data: (loadedAssignment) {
          final assignment =
              loadedAssignment ??
              (_recordingDrafts.isNotEmpty || _isRecording
                  ? _draftAssignment
                  : null);
          if (assignment == null) {
            return Scaffold(
              backgroundColor: AppColors.background,
              appBar: const AppPageHeader(
                gradient: MemberChoirStyle.header,
                titleFontFamily: MemberChoirStyle.displayFont,
                roundedBottom: true,
                title: Text('Thu âm & Luyện tập'),
                showEmptyAccent: true,
              ),
              body: const Center(
                child: Text(
                  'Không tìm thấy bài tập hoặc bạn không có quyền truy cập.',
                  style: TextStyle(color: AppColors.muted),
                ),
              ),
            );
          }

          final permissionUnavailable =
              detailAsync.isLoading ||
              detailAsync.hasError ||
              loadedAssignment == null;
          final canSubmit =
              assignment.canSubmit == true && !permissionUnavailable;
          final scoreId =
              assignment.passage?.referenceMaterialId ??
              assignment.materials
                  .where((item) => item.type == MaterialType.interactiveScore)
                  .firstOrNull
                  ?.id;
          final submissionLock = canSubmit
              ? null
              : _submissionPermissionMessage(
                  assignment,
                  unavailable: permissionUnavailable,
                );
          return Scaffold(
            backgroundColor: AppColors.background,
            appBar: const AppPageHeader(
              gradient: MemberChoirStyle.header,
              titleFontFamily: MemberChoirStyle.displayFont,
              roundedBottom: true,
              title: Text('Thu âm & Luyện tập'),
              showEmptyAccent: true,
            ),
            body: SafeArea(
              child: AntiphonaryBackground(
                child: SingleChildScrollView(
                  padding: AppSpacing.pageInsets,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Header Card
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppColors.primary.withValues(
                                        alpha: 0.1,
                                      ),
                                      borderRadius: BorderRadius.circular(24),
                                    ),
                                    child: Text(
                                      assignment.vocalPart,
                                      style: AppTypography.labelSmall.copyWith(
                                        color: AppColors.primary,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      if (assignment.isOverdue &&
                                          assignment.status !=
                                              PracticeStatus.passed) ...[
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppColors.statusDangerSoft,
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: Text(
                                            'Đã quá hạn',
                                            style: AppTypography.labelSmall
                                                .copyWith(
                                                  color: AppColors.statusDanger,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                      ],
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color:
                                              assignment.status ==
                                                  PracticeStatus.passed
                                              ? AppColors.statusSuccessSoft
                                              : AppColors.surfaceContainerLow,
                                          borderRadius: BorderRadius.circular(
                                            24,
                                          ),
                                          border: Border.all(
                                            color:
                                                assignment.status ==
                                                    PracticeStatus.passed
                                                ? AppColors.statusSuccess
                                                : AppColors.border,
                                          ),
                                        ),
                                        child: Text(
                                          assignment.status.label,
                                          style: AppTypography.labelSmall
                                              .copyWith(
                                                color:
                                                    assignment.status ==
                                                        PracticeStatus.passed
                                                    ? AppColors.statusSuccess
                                                    : null,
                                                fontWeight: FontWeight.bold,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Text(
                                assignment.title,
                                style: AppTypography.titleLarge.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: MemberChoirStyle.ink,
                                  fontFamily: MemberChoirStyle.displayFont,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Bài hát: ${assignment.songTitle}',
                                style: AppTypography.bodySmall,
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  const Icon(
                                    Icons.timer_outlined,
                                    size: 16,
                                    color: AppColors.muted,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'Hạn nộp: ${DateFormat('dd/MM/yyyy HH:mm').format(assignment.dueDate)}',
                                      style: AppTypography.labelSmall,
                                    ),
                                  ),
                                ],
                              ),
                              if (assignment.passage case final passage?) ...[
                                const SizedBox(height: 8),
                                Row(
                                  spacing: 6,
                                  children: [
                                    const Icon(
                                      Icons.music_note_rounded,
                                      color: MemberChoirStyle.wine,
                                      size: 16,
                                    ),
                                    Expanded(
                                      child: Text(
                                        'Đoạn tập · ${passage.label}',
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      PracticeMaterialsPanel(
                        songId: assignment.songId,
                        attachedMaterials: assignment.materials,
                        inlineScoreId: scoreId,
                        onOpenInlineScore: () => _reveal(_practiceScoreKey),
                        canOpen:
                            !_isRecording &&
                            !_isSubmitting &&
                            !_isProcessingAction &&
                            !_isPlayingDraft,
                      ),
                      if (assignment.instruction.trim().isNotEmpty) ...[
                        Card(
                          clipBehavior: Clip.antiAlias,
                          child: ExpansionTile(
                            showTrailingIcon: false,
                            leading: const Icon(
                              Icons.menu_book_rounded,
                              color: AppColors.primary,
                            ),
                            title: Text(
                              'Hướng dẫn từ Ca trưởng',
                              style: AppTypography.titleMedium,
                            ),
                            shape: const Border(),
                            collapsedShape: const Border(),
                            childrenPadding: const EdgeInsets.fromLTRB(
                              20,
                              0,
                              20,
                              18,
                            ),
                            expandedCrossAxisAlignment:
                                CrossAxisAlignment.start,
                            expandedAlignment: Alignment.centerLeft,
                            children: [
                              Text(
                                assignment.instruction,
                                style: AppTypography.bodyMedium,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      if (submissionLock != null && scoreId == null) ...[
                        Container(
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            color: AppColors.statusWarningSoft,
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.info_outline_rounded,
                                color: AppColors.statusWarning,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  submissionLock,
                                  style: AppTypography.bodyMedium,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                      ],

                      if (scoreId != null)
                        _buildPracticeScore(scoreId, submissionLock)
                      else
                        Card(
                          margin: EdgeInsets.zero,
                          color: MemberChoirStyle.ink,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: 12,
                              children: [
                                Row(
                                  spacing: 8,
                                  children: [
                                    Icon(
                                      Icons.circle,
                                      size: 9,
                                      color: _isRecording
                                          ? const Color(0xFFFF7982)
                                          : MemberChoirStyle.gold,
                                    ),
                                    Expanded(
                                      child: Text(
                                        _isRecording
                                            ? 'Đang thu âm...'
                                            : 'Phòng thu âm cá nhân',
                                        style: AppTypography.labelLarge
                                            .copyWith(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                    ),
                                    Text(
                                      _formatTime(
                                        _isRecording ? _recordingSeconds : 0,
                                      ),
                                      style: AppTypography.tabularCounter
                                          .copyWith(
                                            color: Colors.white,
                                            fontSize: 26,
                                          ),
                                    ),
                                  ],
                                ),
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: .07),
                                    border: Border.all(
                                      color: Colors.white54,
                                      width: 1.2,
                                    ),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.all(8),
                                    child:
                                        _isRecording &&
                                            _recordingLevels.isNotEmpty
                                        ? Semantics(
                                            label: 'Mức tín hiệu micro',
                                            child: SizedBox(
                                              height: 48,
                                              width: double.infinity,
                                              child: CustomPaint(
                                                painter: _RecordingLevelPainter(
                                                  _recordingLevels
                                                      .skip(
                                                        _recordingLevels
                                                                    .length >
                                                                40
                                                            ? _recordingLevels
                                                                      .length -
                                                                  40
                                                            : 0,
                                                      )
                                                      .toList(),
                                                ),
                                              ),
                                            ),
                                          )
                                        : const SizedBox(
                                            height: 48,
                                            child: Center(
                                              child: Icon(
                                                Icons.graphic_eq_rounded,
                                                color: MemberChoirStyle.gold,
                                              ),
                                            ),
                                          ),
                                  ),
                                ),
                                if (_isRecording &&
                                    _amplitudeQueried &&
                                    _currentAmplitudeDb <= -50.0 &&
                                    _recordingSeconds >= 2)
                                  Text(
                                    'Micro đang không nhận âm thanh. Hãy kiểm tra lại micro!',
                                    style: AppTypography.bodySmall.copyWith(
                                      color: MemberChoirStyle.softGold,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                Center(
                                  child: Semantics(
                                    button: true,
                                    enabled:
                                        !_isSubmitting &&
                                        !_isProcessingAction &&
                                        (_isRecording || canSubmit),
                                    label: _isRecording
                                        ? 'Dừng thu âm'
                                        : 'Bắt đầu thu âm',
                                    child: GestureDetector(
                                      onTap:
                                          _isSubmitting || _isProcessingAction
                                          ? null
                                          : _isRecording
                                          ? _stopRecording
                                          : canSubmit
                                          ? _startRecording
                                          : null,
                                      child: AnimatedContainer(
                                        duration:
                                            MediaQuery.disableAnimationsOf(
                                              context,
                                            )
                                            ? Duration.zero
                                            : const Duration(milliseconds: 200),
                                        width: 78,
                                        height: 78,
                                        decoration: BoxDecoration(
                                          color: _isRecording
                                              ? MemberChoirStyle.accent
                                              : canSubmit
                                              ? MemberChoirStyle.wine
                                              : AppColors.muted,
                                          border: Border.all(
                                            color: MemberChoirStyle.gold,
                                            width: 2,
                                          ),
                                          shape: BoxShape.circle,
                                        ),
                                        child: Icon(
                                          _isRecording
                                              ? Icons.stop_rounded
                                              : Icons.mic_rounded,
                                          color: Colors.white,
                                          size: 36,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                if (_isRecording || !canSubmit)
                                  Text(
                                    _isRecording
                                        ? 'Chạm nút đỏ để dừng thu âm'
                                        : 'Thu âm đang tạm khóa',
                                    style: AppTypography.bodySmall.copyWith(
                                      color: Colors.white70,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      const SizedBox(height: 20),

                      if (_recordingDrafts.isNotEmpty) ...[
                        Card(
                          key: _draftsKey,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Bản thu của bạn (${_recordingDrafts.length})',
                                  style: AppTypography.titleMedium.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Nghe lại và chọn bản thu để nộp cho ca trưởng.',
                                  style: AppTypography.bodySmall.copyWith(
                                    color: AppColors.muted,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                ..._recordingDrafts.indexed.map(
                                  (entry) => Padding(
                                    padding: EdgeInsets.only(
                                      bottom:
                                          entry.$1 ==
                                              _recordingDrafts.length - 1
                                          ? 0
                                          : 10,
                                    ),
                                    child: _buildRecordingDraftCard(
                                      entry.$2,
                                      assignment,
                                      canSubmit: canSubmit,
                                    ),
                                  ),
                                ),
                                if (canSubmit &&
                                    (assignment.status ==
                                            PracticeStatus.submitted ||
                                        assignment.status ==
                                            PracticeStatus.needsRevision)) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    'Bản nộp mới sẽ thay bản đã nộp.',
                                    style: AppTypography.bodySmall.copyWith(
                                      color: AppColors.muted,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                      ],

                      if (canSubmit) ...[
                        OutlinedButton.icon(
                          onPressed:
                              _isRecording ||
                                  _isSubmitting ||
                                  _isProcessingAction
                              ? null
                              : _importSubmissionDraft,
                          icon: _isImportingDraft
                              ? const HarmoniaNeumeSpinner(size: 20)
                              : const Icon(Icons.upload_file_outlined),
                          label: Text(
                            _isImportingDraft
                                ? 'Đang đọc tệp…'
                                : 'Chọn tệp để nộp',
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Submissions History Card
                      Consumer(
                        builder: (context, ref, _) {
                          final subState = ref.watch(
                            practiceSubmissionsNotifierProvider(
                              widget.assignmentId,
                            ),
                          );
                          if (subState.isLoading && subState.items.isEmpty) {
                            return const Padding(
                              padding: EdgeInsets.symmetric(vertical: 16),
                              child: Center(
                                child: HarmoniaNeumeSpinner(
                                  size: 20,
                                  color: AppColors.primary,
                                ),
                              ),
                            );
                          }
                          if (subState.errorMessage != null &&
                              subState.items.isEmpty) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Center(
                                child: Column(
                                  children: [
                                    Text(
                                      subState.errorMessage!,
                                      style: AppTypography.bodySmall.copyWith(
                                        color: AppColors.error,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 8),
                                    TextButton(
                                      onPressed: () => ref
                                          .read(
                                            practiceSubmissionsNotifierProvider(
                                              widget.assignmentId,
                                            ).notifier,
                                          )
                                          .loadInitial(),
                                      child: const Text('Thử lại'),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }
                          if (subState.items.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          final latestAttemptNo = subState.items.fold<int>(
                            0,
                            (latest, item) => item.attemptNo > latest
                                ? item.attemptNo
                                : latest,
                          );
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(20),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          const Icon(
                                            Icons.history_rounded,
                                            size: 18,
                                            color: AppColors.primary,
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            'Lịch sử nộp bài (${subState.totalCount > 0 ? subState.totalCount : subState.items.length})',
                                            style: AppTypography.titleMedium
                                                .copyWith(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                          ),
                                        ],
                                      ),
                                      const Divider(),
                                      ListView.separated(
                                        shrinkWrap: true,
                                        physics:
                                            const NeverScrollableScrollPhysics(),
                                        itemCount: subState.items.length,
                                        separatorBuilder: (context, sepIndex) =>
                                            const Divider(height: 12),
                                        itemBuilder: (context, index) {
                                          final sub = subState.items[index];
                                          final statusText =
                                              sub.attemptNo < latestAttemptNo
                                              ? 'Đã thay thế'
                                              : sub.status == 'Passed'
                                              ? 'Đạt'
                                              : sub.status == 'NeedsRevision'
                                              ? 'Cần luyện thêm'
                                              : 'Đã nộp';

                                          return ListTile(
                                            contentPadding: EdgeInsets.zero,
                                            title: Text(
                                              'Lần nộp ${sub.attemptNo} • $statusText',
                                              style: AppTypography.titleMedium
                                                  .copyWith(
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                            subtitle: Text(
                                              'Nộp lúc: ${DateFormat('dd/MM/yyyy HH:mm').format(sub.submittedAt)} • ${sub.feedbacks.length} nhận xét',
                                              style: AppTypography.bodySmall,
                                            ),
                                            onTap: () {
                                              context.push(
                                                '/practice-submission/${sub.id}',
                                              );
                                            },
                                          );
                                        },
                                      ),
                                      if (subState.hasNextPage) ...[
                                        const SizedBox(height: 12),
                                        if (subState.isLoadingMore)
                                          const Center(
                                            child: Padding(
                                              padding: EdgeInsets.all(8),
                                              child: HarmoniaNeumeSpinner(
                                                size: 20,
                                                color: AppColors.primary,
                                              ),
                                            ),
                                          )
                                        else if (subState
                                                .loadMoreErrorMessage !=
                                            null)
                                          Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 4,
                                            ),
                                            child: Row(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    subState
                                                        .loadMoreErrorMessage!,
                                                    style: AppTypography
                                                        .bodySmall
                                                        .copyWith(
                                                          color:
                                                              AppColors.error,
                                                        ),
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                TextButton(
                                                  onPressed: () => ref
                                                      .read(
                                                        practiceSubmissionsNotifierProvider(
                                                          widget.assignmentId,
                                                        ).notifier,
                                                      )
                                                      .loadMore(),
                                                  child: const Text('Thử lại'),
                                                ),
                                              ],
                                            ),
                                          )
                                        else
                                          Center(
                                            child: OutlinedButton(
                                              onPressed: () => ref
                                                  .read(
                                                    practiceSubmissionsNotifierProvider(
                                                      widget.assignmentId,
                                                    ).notifier,
                                                  )
                                                  .loadMore(),
                                              child: const Text(
                                                'Tải thêm bản thu',
                                              ),
                                            ),
                                          ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 20),
                            ],
                          );
                        },
                      ),

                      // Feedback Card (if any)
                      if (assignment.feedbackComment != null) ...[
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.rate_review_rounded,
                                      color: AppColors.statusSuccess,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Nhận xét từ Ca trưởng',
                                      style: AppTypography.titleMedium.copyWith(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  assignment.feedbackComment!,
                                  style: AppTypography.bodyMedium,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
    return Theme(
      data: MemberChoirStyle.theme(context),
      child: HarmoniaBlockingOverlay(
        label: _isSubmitting ? 'Đang gửi bản thu…' : null,
        child: screen,
      ),
    );
  }
}

class _RecordingLevelPainter extends CustomPainter {
  const _RecordingLevelPainter(this.levels, {this.progress});

  final List<double> levels;
  final double? progress;

  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / 40;
    final paint = Paint()
      ..color = MemberChoirStyle.gold
      ..strokeCap = StrokeCap.round
      ..strokeWidth = (step * .36).clamp(1.0, 4.0);
    final first = progress == null ? 40 - levels.length : 0;
    for (final (index, level) in levels.indexed) {
      final x = progress == null
          ? (first + index + .5) * step
          : (index + .5) * size.width / levels.length;
      if (progress case final played?) {
        paint.color = (index + .5) / levels.length < played
            ? MemberChoirStyle.wine
            : MemberChoirStyle.border;
      }
      final halfHeight = 1 + level * (size.height / 2 - 2);
      canvas.drawLine(
        Offset(x, size.height / 2 - halfHeight),
        Offset(x, size.height / 2 + halfHeight),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RecordingLevelPainter oldDelegate) =>
      oldDelegate.levels != levels || oldDelegate.progress != progress;
}
