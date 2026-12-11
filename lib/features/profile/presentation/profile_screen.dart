import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/widgets/app_page_header.dart';
import '../../../app/widgets/harmonia_svg_art.dart';
import '../../../app/widgets/member_choir_visuals.dart';
import '../../../app/widgets/stitch_entrance.dart';
import '../../../core/di/core_providers.dart';
import '../../../core/errors/app_exceptions.dart';
import '../../../core/errors/error_messages.dart';
import '../../auth/presentation/auth_notifier.dart';
import '../../lookups/data/lookup_dto.dart';
import '../../lookups/data/lookups_api_service.dart';
import '../../calendar/data/calendar_repository.dart'
    show publicAppSettingsProvider;
import '../data/avatar_image_picker.dart';
import '../data/member_skill_evidence_picker.dart';
import '../data/profile_models.dart';
import '../data/profile_repository.dart';

/// Converts an ISO date or calendar date string (e.g. `2004-05-16` or `2004-05-16T...`)
/// into user-facing `dd/MM/yyyy` format. Returns null if input is null or blank.
String? formatProfileDateOfBirthDisplay(String? dateStr) {
  if (dateStr == null || dateStr.trim().isEmpty) return null;
  final trimmed = dateStr.trim();
  if (RegExp(r'^\d{1,2}/\d{1,2}/\d{4}$').hasMatch(trimmed)) {
    try {
      final d = DateFormat('dd/MM/yyyy').parseStrict(trimmed);
      return DateFormat('dd/MM/yyyy').format(d);
    } catch (_) {
      return trimmed;
    }
  }
  final isoMatch = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(trimmed);
  if (isoMatch != null) {
    final year = int.tryParse(isoMatch.group(1)!);
    final month = int.tryParse(isoMatch.group(2)!);
    final day = int.tryParse(isoMatch.group(3)!);
    if (year != null && month != null && day != null) {
      final dd = day.toString().padLeft(2, '0');
      final mm = month.toString().padLeft(2, '0');
      final yyyy = year.toString().padLeft(4, '0');
      return '$dd/$mm/$yyyy';
    }
  }
  try {
    final parsed = DateTime.parse(trimmed).toUtc();
    return DateFormat('dd/MM/yyyy').format(parsed);
  } catch (_) {
    return trimmed;
  }
}

final _profileDateOfBirthFormatter = TextInputFormatter.withFunction((
  oldValue,
  newValue,
) {
  if (!newValue.composing.isCollapsed) return newValue;

  final input = newValue.text;
  final digits = input.replaceAll('/', '');
  if (!RegExp(r'^[0-9]{0,8}$').hasMatch(digits)) return oldValue;

  final formatted = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index == 2 || index == 4) formatted.write('/');
    formatted.write(digits[index]);
  }
  final addTrailingSeparator =
      (digits.length == 2 || digits.length == 4) &&
      digits.length > oldValue.text.replaceAll('/', '').length;
  if (addTrailingSeparator) formatted.write('/');
  final text = formatted.toString();
  if (text == input) return newValue;

  int mapOffset(int offset) {
    if (offset == input.length) return text.length;
    final digitCount = input.substring(0, offset).replaceAll('/', '').length;
    return digitCount + (digitCount > 2 ? 1 : 0) + (digitCount > 4 ? 1 : 0);
  }

  final selection = newValue.selection;
  return TextEditingValue(
    text: text,
    selection: selection.isValid
        ? selection.copyWith(
            baseOffset: mapOffset(selection.baseOffset),
            extentOffset: mapOffset(selection.extentOffset),
          )
        : selection,
  );
});

final _profileActionButtonStyle = OutlinedButton.styleFrom(
  backgroundColor: AppColors.primarySoft,
  minimumSize: const Size(0, 48),
  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  side: const BorderSide(color: AppColors.primary, width: 1.2),
  textStyle: AppTypography.labelLarge.copyWith(fontWeight: FontWeight.bold),
);

/// Validates user input date string for date of birth.
/// Returns null if valid (or empty since dateOfBirth is optional).
/// Returns a Vietnamese error message if invalid.
String? validateProfileDateOfBirthInput(String? input) {
  if (input == null || input.trim().isEmpty) return null;
  final text = input.trim();
  final regex = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$');
  if (!regex.hasMatch(text)) {
    return 'Ngày sinh không đúng định dạng dd/mm/yyyy.';
  }

  DateTime parsed;
  try {
    parsed = DateFormat('dd/MM/yyyy').parseStrict(text);
  } catch (_) {
    return 'Ngày sinh không hợp lệ (ngày không tồn tại).';
  }

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final calendarDate = DateTime(parsed.year, parsed.month, parsed.day);
  if (calendarDate.isAfter(today)) {
    return 'Ngày sinh không được ở trong tương lai.';
  }
  if (parsed.year < 1900) {
    return 'Năm sinh không hợp lệ.';
  }

  return null;
}

/// Converts a validated `dd/MM/yyyy` string to `yyyy-MM-dd` wire format.
/// Treats parts purely as calendar fields to prevent timezone shifts.
String? convertProfileDisplayDateToIso(String? input) {
  if (input == null || input.trim().isEmpty) return null;
  final text = input.trim();
  final parsed = DateFormat('dd/MM/yyyy').parseStrict(text);
  final y = parsed.year.toString().padLeft(4, '0');
  final m = parsed.month.toString().padLeft(2, '0');
  final d = parsed.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  Key _profileRefreshKey = UniqueKey();
  bool _logoutDialogOpen = false;
  bool _isAvatarUpdating = false;
  late final AppLifecycleListener _lifecycleListener;

  Future<void> _deleteTemporaryEvidence(String path) async {
    try {
      await File(path).delete();
    } on FileSystemException {
      // The operating system may already have removed the temporary file.
    }
  }

  Future<void> _reloadAvatar() async {
    ref.invalidate(currentMemberProfileProvider);
    setState(() => _profileRefreshKey = UniqueKey());
  }

  String _avatarErrorMessage(Object error) {
    if (error is AppException) {
      return switch (error.code) {
        'AVATAR_FILE_TOO_LARGE' => 'Ảnh đại diện không được vượt quá 2 MB.',
        'AVATAR_FILE_TYPE_NOT_ALLOWED' => 'Chỉ hỗ trợ ảnh JPG, PNG hoặc WEBP.',
        'AVATAR_FILE_REQUIRED' => 'Không tìm thấy tệp ảnh đã chọn.',
        'EXTERNAL_STORAGE_FAILED' =>
          'Máy chủ chưa lưu được ảnh. Vui lòng thử lại sau.',
        _ => ErrorMessages.forException(
          error,
          defaultMessage: 'Không thể cập nhật ảnh đại diện. Vui lòng thử lại.',
        ),
      };
    }
    if (error is PlatformException) {
      return switch (error.code) {
        'AVATAR_FILE_TOO_LARGE' => 'Ảnh đại diện không được vượt quá 2 MB.',
        'AVATAR_FILE_TYPE_NOT_ALLOWED' => 'Chỉ hỗ trợ ảnh JPG, PNG hoặc WEBP.',
        _ => 'Không thể mở thư viện ảnh. Vui lòng thử lại.',
      };
    }
    return 'Không thể cập nhật ảnh đại diện. Vui lòng thử lại.';
  }

  Future<void> _pickAndUploadAvatar(ProfileRepository repo) async {
    if (_isAvatarUpdating) return;
    setState(() => _isAvatarUpdating = true);
    String? selectedPath;
    try {
      selectedPath = await AvatarImagePicker().pickImage();
      if (!mounted || selectedPath == null) return;
      await repo.updateAvatar(selectedPath);
      if (!mounted) return;
      await _reloadAvatar();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Đã cập nhật ảnh đại diện.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_avatarErrorMessage(error))));
    } finally {
      if (selectedPath != null) {
        try {
          final file = File(selectedPath);
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      if (mounted) setState(() => _isAvatarUpdating = false);
    }
  }

  Future<void> _deleteAvatar(ProfileRepository repo) async {
    if (_isAvatarUpdating) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Xóa ảnh đại diện?'),
        content: const Text('Bạn có thể thêm ảnh mới bất cứ lúc nào.'),
        actions: [
          MemberChoirStyle.pairedActions(
            cancel: OutlinedButton(
              style: MemberChoirStyle.cancelButtonStyle,
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Hủy'),
            ),
            confirm: TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Xóa ảnh'),
            ),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;

    setState(() => _isAvatarUpdating = true);
    try {
      await repo.deleteAvatar();
      if (!mounted) return;
      await _reloadAvatar();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Đã xóa ảnh đại diện.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_avatarErrorMessage(error))));
    } finally {
      if (mounted) setState(() => _isAvatarUpdating = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onResume: () {
        if (!ref.read(sessionManagerProvider).isAuthenticated) return;
        unawaited(ref.read(signalRServiceProvider).connect());
        unawaited(ref.read(memberSkillsNotifierProvider.notifier).refresh());
      },
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  Future<void> _refreshProfile() async {
    final synced = await ref
        .read(authNotifierProvider.notifier)
        .synchronizeAccount();
    if (!mounted || !ref.read(sessionManagerProvider).isAuthenticated) return;
    if (!synced) {
      final message = ref.read(authNotifierProvider).errorMessage;
      if (message != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    }
    ref.invalidate(currentMemberProfileProvider);
    ref.invalidate(currentMemberSkillsProvider);
    ref.read(memberSkillsNotifierProvider.notifier).refresh();
    setState(() {
      _profileRefreshKey = UniqueKey();
    });
  }

  void _showEditProfileDialog(
    BuildContext context,
    ProfileRepository repo,
    MemberProfileDto profile,
  ) {
    final nameController = TextEditingController(text: profile.fullName);
    final phoneController = TextEditingController(text: profile.phone ?? '');
    final dobController = TextEditingController(
      text: formatProfileDateOfBirthDisplay(profile.dateOfBirth) ?? '',
    );
    bool isSaving = false;
    var saintName = profile.saintName ?? '';
    var selectedGender = profile.gender;
    String? dobError;
    String? errorMessage;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom + 20,
                left: 20,
                right: 20,
                top: 8,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Cập nhật hồ sơ ca viên',
                            style: AppTypography.headlineSmall,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Text('Họ và tên *', style: AppTypography.labelLarge),
                    const SizedBox(height: 6),
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        hintText: 'Nhập họ và tên...',
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Tên thánh (không bắt buộc)',
                      style: AppTypography.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    TextFormField(
                      initialValue: saintName,
                      enabled: !isSaving,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        hintText: 'Ví dụ: Giuse',
                      ),
                      onChanged: (value) => saintName = value,
                    ),
                    const SizedBox(height: 14),
                    Text('Số điện thoại', style: AppTypography.labelLarge),
                    const SizedBox(height: 6),
                    TextField(
                      controller: phoneController,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        hintText: 'VD: 0912345678',
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text('Ngày sinh', style: AppTypography.labelLarge),
                    const SizedBox(height: 6),
                    TextField(
                      controller: dobController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [_profileDateOfBirthFormatter],
                      decoration: InputDecoration(
                        hintText: 'dd/mm/yyyy',
                        prefixIcon: const Icon(Icons.calendar_today_outlined),
                        errorText: dobError,
                      ),
                      onChanged: (input) {
                        final validation = input.length == 10
                            ? validateProfileDateOfBirthInput(input)
                            : null;
                        if (dobError != validation) {
                          setModalState(() => dobError = validation);
                        }
                      },
                    ),
                    const SizedBox(height: 14),
                    Text('Giới tính', style: AppTypography.labelLarge),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<MemberGender>(
                      icon: MemberChoirStyle.choiceIcon,
                      iconEnabledColor: MemberChoirStyle.wine,
                      decoration: MemberChoirStyle.choiceDecoration(
                        const InputDecoration(),
                      ),
                      initialValue: selectedGender,
                      isExpanded: true,
                      style: Theme.of(context).textTheme.bodyLarge,
                      hint: const Text('Chưa cập nhật'),
                      items: [
                        for (final gender in MemberGender.values)
                          DropdownMenuItem(
                            value: gender,
                            child: Text(gender.label),
                          ),
                      ],
                      onChanged: isSaving
                          ? null
                          : (value) =>
                                setModalState(() => selectedGender = value),
                    ),
                    if (errorMessage != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        errorMessage!,
                        style: AppTypography.bodySmall.copyWith(
                          color: AppColors.statusDanger,
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                      ),
                      onPressed: isSaving
                          ? null
                          : () async {
                              final name = nameController.text.trim();
                              if (name.isEmpty) {
                                setModalState(() {
                                  errorMessage =
                                      'Họ và tên không được để trống.';
                                });
                                return;
                              }

                              final trimmedSaintName = saintName.trim();
                              if (trimmedSaintName.length > 50) {
                                setModalState(() {
                                  errorMessage =
                                      'Tên thánh không được vượt quá 50 ký tự.';
                                });
                                return;
                              }

                              final dobValidation =
                                  validateProfileDateOfBirthInput(
                                    dobController.text,
                                  );
                              if (dobValidation != null) {
                                setModalState(() {
                                  dobError = dobValidation;
                                  errorMessage = null;
                                });
                                return;
                              }

                              setModalState(() {
                                isSaving = true;
                                dobError = null;
                                errorMessage = null;
                              });

                              try {
                                final nav = Navigator.of(context);
                                final messenger = ScaffoldMessenger.of(
                                  this.context,
                                );
                                final phone = phoneController.text.trim();
                                final dobText = dobController.text.trim();
                                final dobIso = convertProfileDisplayDateToIso(
                                  dobText,
                                );

                                // Update profile via MemberProfiles
                                await repo.updateProfile(
                                  UpdateMyMemberProfileRequest(
                                    fullName: name,
                                    saintName: trimmedSaintName,
                                    gender: selectedGender,
                                    phone: phone.isNotEmpty
                                        ? phone
                                        : profile.phone,
                                    dateOfBirth: dobText.isNotEmpty
                                        ? dobIso
                                        : profile.dateOfBirth,
                                  ),
                                );

                                if (!mounted) return;
                                if (context.mounted) nav.pop();
                                _refreshProfile();
                                messenger.showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Đã cập nhật hồ sơ thành công!',
                                    ),
                                    backgroundColor: AppColors.statusSuccess,
                                  ),
                                );
                              } catch (e) {
                                if (!context.mounted) return;
                                setModalState(() {
                                  isSaving = false;
                                  errorMessage = ErrorMessages.forException(
                                    e,
                                    defaultMessage: 'Không thể cập nhật hồ sơ. Vui lòng thử lại.',
                                  );
                                });
                              }
                            },
                      child: isSaving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: HarmoniaNeumeSpinner(
                                size: 20,
                                color: AppColors.onPrimary,
                              ),
                            )
                          : const Text('Lưu thay đổi'),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showDeclareSkillDialog(
    BuildContext context,
    ProfileRepository repo,
    MemberGender? memberGender,
  ) {
    final selectedSkills = <String, SkillDto>{};
    final lockedSkillIds = <String>{};
    String? evidencePath;
    String? evidenceFileName;
    final session = ref.read(sessionManagerProvider);
    final epoch = session.sessionEpoch;

    bool isSubmitting = false;
    String? errorMessage;
    final catalogRequest = ref.read(lookupsApiServiceProvider).getSkills();
    Future<void> loadExistingDeclarations() async {
      var pageNumber = 1;
      while (session.sessionEpoch == epoch) {
        final page = await repo.getSkillsPaged(pageNumber: pageNumber);
        lockedSkillIds.addAll(
          page.items
              .where((skill) =>
                  skill.status == SkillApprovalStatus.pending ||
                  skill.status == SkillApprovalStatus.approved)
              .map((skill) => skill.skillId.toLowerCase()),
        );
        if (!page.hasNextPage) return;
        pageNumber++;
      }
    }

    final skillsRequest = (catalogRequest, loadExistingDeclarations()).wait
        .then((result) => result.$1);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      enableDrag: false,
      isDismissible: false,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      builder: (context) => Theme(
        data: MemberChoirStyle.theme(context),
        child: FutureBuilder<List<SkillDto>>(
          future: skillsRequest,
          builder: (context, snapshot) => StatefulBuilder(
            builder: (context, setModalState) {
              final loading = snapshot.connectionState != ConnectionState.done;
              final availableSkills = snapshot.data ?? const <SkillDto>[];
              String? blockedReasonFor(SkillDto skill) =>
                  lockedSkillIds.contains(skill.id.toLowerCase())
                  ? 'MEMBER_SKILL_ALREADY_DECLARED'
                  : skill.gender == null
                  ? null
                  : memberGender == null
                  ? 'MEMBER_SKILL_GENDER_REQUIRED'
                  : memberGender != skill.gender
                  ? 'MEMBER_SKILL_GENDER_MISMATCH'
                  : null;
              final canSubmit = !isSubmitting && selectedSkills.isNotEmpty;
              void close() => Navigator.of(context).pop();

              Future<void> submit() async {
                final choices = selectedSkills.values.toList();
                if (isSubmitting ||
                    choices.isEmpty ||
                    session.sessionEpoch != epoch) {
                  return;
                }
                final messenger = ScaffoldMessenger.of(this.context);
                setModalState(() {
                  isSubmitting = true;
                  errorMessage = null;
                });

                final failures = <String>[];
                final uploadFailures = <String>[];
                final SkillDeclaration<MemberSkill> result;
                try {
                  result = await repo.declareSkills(
                    choices.map((skill) => skill.id).toList(),
                  );
                } catch (error) {
                  if (!context.mounted || session.sessionEpoch != epoch) return;
                  setModalState(() {
                    isSubmitting = false;
                    errorMessage = ErrorMessages.forException(error);
                  });
                  return;
                }
                final declaredBySkillId = {
                  for (final item in result.declared)
                    item.skillId.toLowerCase(): item,
                };
                var submitted = 0;
                var duplicates = 0;
                for (final skill in choices) {
                  if (!mounted ||
                      !context.mounted ||
                      session.sessionEpoch != epoch) {
                    return;
                  }
                  final key = skill.id.toLowerCase();
                  final declared = declaredBySkillId[key];
                  if (declared == null) {
                    final code = result.failed[key];
                    if (code == 'MEMBER_SKILL_ALREADY_DECLARED') {
                      duplicates++;
                      lockedSkillIds.add(key);
                      selectedSkills.remove(skill.id);
                      continue;
                    }
                    failures.add(
                      '${skill.name}: ${code == null ? 'Chưa nhận được kết quả từ máy chủ.' : ErrorMessages.getMessage(code)}',
                    );
                    continue;
                  }
                  submitted++;
                  lockedSkillIds.add(key);
                  selectedSkills.remove(skill.id);
                  final evidence = evidencePath;
                  if (evidence != null) {
                    try {
                      await repo.uploadSkillEvidence(
                        id: declared.id,
                        filePath: evidence,
                      );
                    } catch (error) {
                      uploadFailures.add(
                        '${skill.name}: ${ErrorMessages.forException(error)}',
                      );
                    }
                  }
                }
                if (!mounted ||
                    !context.mounted ||
                    session.sessionEpoch != epoch) {
                  return;
                }
                if (submitted > 0 || duplicates > 0) {
                  ref.invalidate(currentMemberSkillsProvider);
                  unawaited(
                    ref.read(memberSkillsNotifierProvider.notifier).refresh(),
                  );
                }
                final evidenceWarning = uploadFailures.isEmpty
                    ? ''
                    : '\nMinh chứng chưa tải lên: ${uploadFailures.join('; ')}. Mở kỹ năng vừa khai báo để thử gửi lại minh chứng.';
                if (failures.isEmpty && duplicates == 0) {
                  close();
                  messenger.showSnackBar(
                    SnackBar(
                      content: Text(
                        'Đã gửi $submitted bản khai kỹ năng. Đang chờ duyệt.$evidenceWarning',
                      ),
                      backgroundColor: uploadFailures.isEmpty
                          ? AppColors.statusSuccess
                          : null,
                    ),
                  );
                } else {
                  setModalState(() {
                    isSubmitting = false;
                    errorMessage = [
                      if (submitted > 0) 'Đã gửi $submitted bản khai.',
                      if (duplicates > 0)
                        '$duplicates kỹ năng đã khai báo được khóa trong danh sách.',
                      if (failures.isNotEmpty)
                        'Chưa gửi được:\n${failures.join('\n')}',
                      if (evidenceWarning.isNotEmpty) evidenceWarning.trim(),
                    ].join('\n');
                  });
                }
              }

              final pinEvidence =
                  MediaQuery.textScalerOf(context).scale(14) <= 16 &&
                  MediaQuery.sizeOf(context).height >= 680;
              final evidenceSection = Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text.rich(
                      TextSpan(
                        children: [
                          const TextSpan(
                            text: 'Minh chứng cho các kỹ năng đã chọn ',
                          ),
                          TextSpan(
                            text: '(không bắt buộc)',
                            style: AppTypography.bodySmall.copyWith(
                              fontSize: 11,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                      style: AppTypography.labelLarge.copyWith(fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: MemberChoirStyle.blush.withValues(
                          alpha: .45,
                        ),
                        foregroundColor: MemberChoirStyle.ink,
                        padding: const EdgeInsets.all(12),
                        minimumSize: const Size.fromHeight(80),
                        side: const BorderSide(color: MemberChoirStyle.blush),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: isSubmitting
                          ? null
                          : () async {
                              try {
                                final path = await MemberSkillEvidencePicker()
                                    .pickFile();
                                if (path == null || !context.mounted) {
                                  return;
                                }
                                final previousPath = evidencePath;
                                setModalState(() {
                                  evidencePath = path;
                                  evidenceFileName = File(path)
                                      .uri
                                      .pathSegments
                                      .last;
                                  errorMessage = null;
                                });
                                if (previousPath != null) {
                                  unawaited(
                                    _deleteTemporaryEvidence(previousPath),
                                  );
                                }
                              } catch (error) {
                                if (!context.mounted) return;
                                setModalState(() {
                                  errorMessage = ErrorMessages.forException(
                                    error,
                                    defaultMessage:
                                        'Không thể mở thư viện tệp.',
                                  );
                                });
                              }
                            },
                      child: Row(
                        spacing: 10,
                        children: [
                          Container(
                            width: 40,
                            height: 48,
                            decoration: BoxDecoration(
                              color: MemberChoirStyle.blush,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(
                              Icons.graphic_eq_rounded,
                              color: MemberChoirStyle.wine,
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 3,
                              children: [
                                Text(
                                  evidenceFileName == null
                                      ? 'Chọn ghi âm hoặc video'
                                      : 'Đổi tệp minh chứng',
                                  style: AppTypography.bodySmall.copyWith(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  'Hỗ trợ MP3, M4A, WAV (tối đa 20 MB); MP4, MOV (tối đa 100 MB).',
                                  style: AppTypography.bodySmall.copyWith(
                                    fontSize: 11,
                                    color: AppColors.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const CircleAvatar(
                            radius: 15,
                            backgroundColor: MemberChoirStyle.blush,
                            child: Icon(
                              Icons.file_upload_outlined,
                              size: 18,
                              color: MemberChoirStyle.wine,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (evidenceFileName != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.attach_file_rounded,
                              size: 16,
                              color: AppColors.muted,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                evidenceFileName!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.bodySmall,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Bỏ tệp minh chứng',
                              visualDensity: VisualDensity.compact,
                              onPressed: isSubmitting
                                  ? null
                                  : () {
                                      final previousPath = evidencePath;
                                      setModalState(() {
                                        evidencePath = null;
                                        evidenceFileName = null;
                                      });
                                      if (previousPath != null) {
                                        unawaited(
                                          _deleteTemporaryEvidence(
                                            previousPath,
                                          ),
                                        );
                                      }
                                    },
                              icon: const Icon(Icons.close_rounded, size: 18),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              );

              return PopScope(
                canPop: !isSubmitting,
                child: Padding(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.viewInsetsOf(context).bottom,
                  ),
                  child: FractionallySizedBox(
                    heightFactor: .93,
                    child: SafeArea(
                      top: false,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 8, 12),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 10,
                              children: [
                                const CircleAvatar(
                                  backgroundColor: MemberChoirStyle.wine,
                                  foregroundColor: Colors.white,
                                  child: Icon(Icons.menu_book_outlined),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    spacing: 4,
                                    children: [
                                      Text(
                                        'Khai báo kỹ năng mới',
                                        style: AppTypography.headlineSmall
                                            .copyWith(
                                              fontSize: 20,
                                              color: MemberChoirStyle.wine,
                                              fontFamily:
                                                  MemberChoirStyle.displayFont,
                                            ),
                                      ),
                                      Text(
                                        'Chọn một hoặc nhiều kỹ năng để gửi tới Ca trưởng xem xét và phê duyệt.',
                                        style: AppTypography.bodySmall.copyWith(
                                          color: AppColors.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Đóng',
                                  onPressed: isSubmitting ? null : close,
                                  icon: const Icon(Icons.close_rounded),
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          Expanded(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                16,
                                16,
                                20,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    'Chuyên môn phụng vụ đăng ký *',
                                    style: AppTypography.labelLarge,
                                  ),
                                  const SizedBox(height: 6),
                                  if (loading)
                                    const Padding(
                                      padding: EdgeInsets.all(16),
                                      child: Center(
                                        child: HarmoniaNeumeSpinner(size: 20),
                                      ),
                                    )
                                  else if (availableSkills.isEmpty)
                                    Text(
                                      snapshot.hasError
                                          ? ErrorMessages.forException(
                                              snapshot.error,
                                              defaultMessage: 'Không thể tải danh sách kỹ năng.',
                                            )
                                          : 'Không có danh mục kỹ năng khả dụng.',
                                      style: AppTypography.bodySmall.copyWith(
                                        color: AppColors.statusDanger,
                                      ),
                                    )
                                  else
                                    Column(
                                      children: [
                                        for (final skill in [
                                          ...availableSkills.where(
                                            (skill) =>
                                                blockedReasonFor(skill) == null,
                                          ),
                                          ...availableSkills.where(
                                            (skill) =>
                                                blockedReasonFor(skill) != null,
                                          ),
                                        ])
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              bottom: 4,
                                            ),
                                            child: Material(
                                              color:
                                                  blockedReasonFor(skill) == null
                                                  ? Colors.white
                                                  : AppColors
                                                        .surfaceContainerLow,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              child: CheckboxListTile(
                                                dense: true,
                                                minTileHeight: 36,
                                                visualDensity:
                                                    const VisualDensity(
                                                      horizontal: -3,
                                                      vertical: -3,
                                                    ),
                                                checkboxScaleFactor: .85,
                                                activeColor:
                                                    MemberChoirStyle.ink,
                                                contentPadding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 2,
                                                    ),
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                  side: BorderSide(
                                                    color:
                                                        blockedReasonFor(skill) ==
                                                            null
                                                        ? AppColors
                                                              .outlineVariant
                                                        : Colors.transparent,
                                                  ),
                                                ),
                                                controlAffinity:
                                                    ListTileControlAffinity
                                                        .leading,
                                                title: Text(
                                                  skill.name,
                                                  style: AppTypography.bodySmall
                                                      .copyWith(
                                                        fontSize: 13,
                                                        fontWeight:
                                                            selectedSkills
                                                                .containsKey(
                                                                  skill.id,
                                                                )
                                                            ? FontWeight.w600
                                                            : FontWeight.w500,
                                                        color:
                                                            blockedReasonFor(
                                                                  skill,
                                                                ) ==
                                                                null
                                                            ? MemberChoirStyle
                                                                  .ink
                                                            : AppColors.muted,
                                                      ),
                                                ),
                                                subtitle: switch (blockedReasonFor(
                                                  skill,
                                                )) {
                                                  final code? => Text(
                                                    ErrorMessages.getMessage(
                                                      code,
                                                    ),
                                                    style: AppTypography
                                                        .bodySmall
                                                        .copyWith(
                                                          fontSize: 11,
                                                          color:
                                                              AppColors.muted,
                                                        ),
                                                  ),
                                                  null => null,
                                                },
                                                secondary:
                                                    blockedReasonFor(skill) ==
                                                        null
                                                    ? null
                                                    : const Icon(
                                                        Icons
                                                            .info_outline_rounded,
                                                        size: 16,
                                                        color: AppColors.muted,
                                                      ),
                                                value: selectedSkills
                                                    .containsKey(skill.id),
                                                onChanged:
                                                    isSubmitting ||
                                                        blockedReasonFor(skill) !=
                                                            null
                                                    ? null
                                                    : (
                                                        selected,
                                                      ) => setModalState(() {
                                                        if (selected == true) {
                                                          if (selectedSkills.length >= 10) {
                                                            errorMessage = 'Chọn tối đa 10 kỹ năng mỗi lần.';
                                                            return;
                                                          }
                                                          selectedSkills[skill
                                                                  .id] =
                                                              skill;
                                                        } else {
                                                          selectedSkills.remove(
                                                            skill.id,
                                                          );
                                                        }
                                                        errorMessage = null;
                                                      }),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  if (!pinEvidence) evidenceSection,
                                ],
                              ),
                            ),
                          ),
                          if (pinEvidence) evidenceSection,
                          const Divider(height: 1),
                          if (errorMessage != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxHeight: 120,
                                ),
                                child: SingleChildScrollView(
                                  child: Text(
                                    errorMessage!,
                                    style: AppTypography.bodySmall.copyWith(
                                      color: AppColors.statusDanger,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                            child: MemberChoirStyle.pairedActions(
                              cancel: OutlinedButton(
                                style: MemberChoirStyle.cancelButtonStyle
                                    .copyWith(
                                      foregroundColor:
                                          const WidgetStatePropertyAll(
                                            MemberChoirStyle.wine,
                                          ),
                                      backgroundColor:
                                          const WidgetStatePropertyAll(
                                            MemberChoirStyle.paper,
                                          ),
                                      side: WidgetStatePropertyAll(
                                        BorderSide(
                                          color: MemberChoirStyle.wine
                                              .withValues(alpha: .35),
                                        ),
                                      ),
                                      shape: WidgetStatePropertyAll(
                                        RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                        ),
                                      ),
                                    ),
                                onPressed: isSubmitting ? null : close,
                                child: const Text('Hủy'),
                              ),
                              confirm: FilledButton.icon(
                                onPressed: canSubmit ? submit : null,
                                icon: isSubmitting
                                    ? const SizedBox.square(
                                        dimension: 18,
                                        child: HarmoniaNeumeSpinner(
                                          size: 20,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Icon(Icons.send_outlined, size: 18),
                                label: Text(
                                  'Gửi bản khai kỹ năng (${selectedSkills.length})',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ).whenComplete(() {
      final path = evidencePath;
      if (path != null) unawaited(_deleteTemporaryEvidence(path));
    });
  }

  void _showSkillDetailDialog(BuildContext context, String skillId) {
    var isUploadingEvidence = false;
    double? evidenceUploadProgress;
    String? evidenceUploadError;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return Consumer(
          builder: (context, ref, _) {
            return StatefulBuilder(
              builder: (context, setSheetState) => FutureBuilder<MemberSkill?>(
                future: ref.watch(memberSkillDetailProvider(skillId).future),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(
                        child: HarmoniaNeumeSpinner(color: AppColors.primary),
                      ),
                    );
                  }
                  if (snapshot.hasError) {
                    return Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.error_outline_rounded,
                            size: 40,
                            color: AppColors.statusDanger,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Không thể tải chi tiết kỹ năng: ${snapshot.error}',
                            style: AppTypography.bodyMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 20),
                          ElevatedButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('Đóng'),
                          ),
                        ],
                      ),
                    );
                  }

                  final skill = snapshot.data;
                  if (skill == null) {
                    return Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Không tìm thấy thông tin kỹ năng.'),
                          const SizedBox(height: 20),
                          ElevatedButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('Đóng'),
                          ),
                        ],
                      ),
                    );
                  }

                  final (badgeFg, badgeBg, icon) = _skillStatusAppearance(
                    skill.status,
                  );
                  final isRevoked = skill.status == SkillApprovalStatus.revoked;
                  final reason =
                      (isRevoked ? skill.revokeReason : skill.rejectReason)
                          ?.trim();

                  return Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Chi tiết kỹ năng',
                              style: AppTypography.titleLarge,
                            ),
                            IconButton(
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                          ],
                        ),
                        const Divider(),
                        const SizedBox(height: 8),
                        Text(
                          skill.name,
                          style: AppTypography.headlineSmall.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          skill.categoryName,
                          style: AppTypography.bodyMedium.copyWith(
                            color: AppColors.muted,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: _ProfileBadge(
                            label: skill.status.label,
                            color: badgeFg,
                            fill: badgeBg,
                            icon: icon,
                          ),
                        ),
                        const SizedBox(height: 20),
                        if (skill.declaredAt != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              'Ngày khai báo: ${DateFormat('dd/MM/yyyy HH:mm').format(skill.declaredAt!)}',
                              style: AppTypography.bodySmall,
                            ),
                          ),
                        if (skill.approvedAt != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              'Ngày duyệt: ${DateFormat('dd/MM/yyyy HH:mm').format(skill.approvedAt!)}',
                              style: AppTypography.bodySmall,
                            ),
                          ),
                        if (skill.revokedAt case final date? when isRevoked)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              'Ngày thu hồi: ${DateFormat('dd/MM/yyyy HH:mm').format(date)}',
                              style: AppTypography.bodySmall,
                            ),
                          ),
                        if ((isRevoked ||
                                skill.status == SkillApprovalStatus.rejected) &&
                            reason != null &&
                            reason.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.statusDangerSoft,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isRevoked
                                      ? 'Lý do thu hồi:'
                                      : 'Lý do từ chối từ Ca trưởng:',
                                  style: AppTypography.labelSmall.copyWith(
                                    color: AppColors.statusDanger,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  reason,
                                  style: AppTypography.bodySmall.copyWith(
                                    color: AppColors.statusDanger,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (skill.evidence != null) ...[
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  skill.evidence!.type == 'Voice'
                                      ? Icons.mic_none_rounded
                                      : Icons.videocam_outlined,
                                  color: AppColors.primary,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        skill.evidence!.fileName,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTypography.labelLarge,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${skill.evidence!.type == 'Voice' ? 'Ghi âm' : 'Video'} • ${(skill.evidence!.fileSizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB',
                                        style: AppTypography.bodySmall.copyWith(
                                          color: AppColors.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (skill.status == SkillApprovalStatus.pending) ...[
                          if (evidenceUploadError != null) ...[
                            const SizedBox(height: 10),
                            Text(
                              evidenceUploadError!,
                              style: AppTypography.bodySmall.copyWith(
                                color: AppColors.statusDanger,
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: isUploadingEvidence
                                ? null
                                : () async {
                                    String? path;
                                    try {
                                      path = await MemberSkillEvidencePicker()
                                          .pickFile();
                                    } catch (error) {
                                      if (!context.mounted) return;
                                      setSheetState(() {
                                        evidenceUploadError =
                                            ErrorMessages.forException(
                                              error,
                                              defaultMessage:
                                                  'Không thể mở thư viện tệp.',
                                            );
                                      });
                                      return;
                                    }
                                    if (path == null || !context.mounted) {
                                      return;
                                    }
                                    setSheetState(() {
                                      isUploadingEvidence = true;
                                      evidenceUploadProgress = 0;
                                      evidenceUploadError = null;
                                    });
                                    try {
                                      await ref
                                          .read(profileRepositoryProvider)
                                          .uploadSkillEvidence(
                                            id: skill.id,
                                            filePath: path,
                                            onSendProgress: (sent, total) {
                                              if (total > 0 &&
                                                  context.mounted) {
                                                setSheetState(() {
                                                  evidenceUploadProgress =
                                                      sent / total;
                                                });
                                              }
                                            },
                                          );
                                      if (!context.mounted) return;
                                      setSheetState(() {
                                        isUploadingEvidence = false;
                                        evidenceUploadProgress = null;
                                      });
                                      ref.invalidate(
                                        memberSkillDetailProvider(skill.id),
                                      );
                                      await ref
                                          .read(
                                            memberSkillsNotifierProvider
                                                .notifier,
                                          )
                                          .refresh();
                                      if (mounted) {
                                        ScaffoldMessenger.of(this.context)
                                            .showSnackBar(
                                              const SnackBar(
                                                content: Text(
                                                  'Đã gửi minh chứng cho Ca trưởng.',
                                                ),
                                              ),
                                            );
                                      }
                                    } catch (error) {
                                      if (!context.mounted) return;
                                      setSheetState(() {
                                        isUploadingEvidence = false;
                                        evidenceUploadProgress = null;
                                        evidenceUploadError =
                                            ErrorMessages.forException(
                                              error,
                                              defaultMessage: 'Không thể tải minh chứng lên. Vui lòng thử lại.',
                                            );
                                      });
                                    } finally {
                                      try {
                                        await File(path).delete();
                                      } on FileSystemException {
                                        // The operating system may already have removed the temporary file.
                                      }
                                    }
                                  },
                            icon: isUploadingEvidence
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: HarmoniaNeumeSpinner(size: 20),
                                  )
                                : const Icon(Icons.upload_file_rounded),
                            label: Text(
                              isUploadingEvidence
                                  ? 'Đang tải ${(100 * (evidenceUploadProgress ?? 0)).round()}%'
                                  : skill.evidence == null
                                  ? 'Gửi minh chứng ghi âm / video'
                                  : 'Thay minh chứng',
                            ),
                          ),
                          if (isUploadingEvidence &&
                              evidenceUploadProgress != null) ...[
                            const SizedBox(height: 8),
                            LinearProgressIndicator(
                              value: evidenceUploadProgress,
                              color: AppColors.primary,
                            ),
                          ],
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              'Ghi âm tối đa 20 MB; video tối đa 100 MB. Chỉ có thể gửi khi kỹ năng đang chờ duyệt.',
                              style: AppTypography.bodySmall.copyWith(
                                color: AppColors.muted,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        ElevatedButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('Đóng'),
                        ),
                      ],
                    ),
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _showLogoutDialog(BuildContext context) async {
    if (_logoutDialogOpen || ref.read(authNotifierProvider).isLoading) return;
    _logoutDialogOpen = true;
    final session = ref.read(sessionManagerProvider);
    final epoch = session.sessionEpoch;
    final router = GoRouter.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Đăng xuất'),
          content: const Text(
            'Bạn có chắc chắn muốn kết thúc phiên đăng nhập trên thiết bị này?',
          ),
          actions: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(
                      0,
                      MemberChoirStyle.dialogActionHeight,
                    ),
                  ),
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('Đăng xuất'),
                ),
                OutlinedButton(
                  style: MemberChoirStyle.cancelButtonStyle,
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Hủy'),
                ),
              ],
            ),
          ],
        );
      },
    );
    _logoutDialogOpen = false;
    if (!mounted || confirmed != true || session.sessionEpoch != epoch) return;
    final notifier = ref.read(authNotifierProvider.notifier);
    await notifier.logout();
    if (session.isAuthenticated || session.sessionEpoch != epoch + 1) return;
    router.go('/login');
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(profileRepositoryProvider);
    final skills = ref.watch(memberSkillsNotifierProvider);
    final skillsNotifier = ref.read(memberSkillsNotifierProvider.notifier);
    final profileFuture = ref.watch(currentMemberProfileProvider.future);
    final settings = ref.watch(publicAppSettingsProvider).asData?.value;
    final parishName = settings?.parishName.trim() ?? '';
    final busy = ref.watch(
      authNotifierProvider.select((auth) => auth.isLoading),
    );

    return Theme(
      data: MemberChoirStyle.theme(context),
      child: FutureBuilder<MemberProfileDto>(
        key: _profileRefreshKey,
        future: profileFuture,
        builder: (context, snapshot) {
          final profile = snapshot.data;
          final loading = snapshot.connectionState == ConnectionState.waiting;
          return Scaffold(
            backgroundColor: AppColors.background,
            appBar: AppPageHeader(
              gradient: MemberChoirStyle.header,
              titleFontFamily: MemberChoirStyle.displayFont,
              title: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (parishName.isNotEmpty)
                    Text(
                      parishName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.labelSmall.copyWith(
                        color: MemberChoirStyle.softGold,
                      ),
                    ),
                  const Text(
                    'Hồ sơ ca viên',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
              actions: [
                IconButton(
                  tooltip: 'Yêu cầu và lời mời ca đoàn',
                  onPressed: () => context.push('/choir-membership'),
                  icon: const Icon(Icons.groups_outlined),
                ),
                IconButton(
                  tooltip: 'Ảnh đại diện',
                  onPressed: profile == null || _isAvatarUpdating
                      ? null
                      : () => _showAvatarActions(repo, profile),
                  icon: _isAvatarUpdating
                      ? const SizedBox.square(
                          dimension: 20,
                          child: HarmoniaNeumeSpinner(
                            size: 20,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.photo_camera_outlined),
                ),
              ],
            ),
            body: SafeArea(
              top: false,
              child: loading
                  ? const Center(child: HarmoniaNeumeSpinner())
                  : snapshot.hasError || profile == null
                  ? Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 12,
                          children: [
                            const Icon(
                              Icons.error_outline_rounded,
                              size: 48,
                              color: AppColors.statusDanger,
                            ),
                            const Text(
                              'Không thể tải dữ liệu hồ sơ từ máy chủ.',
                              textAlign: TextAlign.center,
                            ),
                            ElevatedButton(
                              onPressed: _refreshProfile,
                              child: const Text('Thử lại'),
                            ),
                            TextButton(
                              onPressed: busy
                                  ? null
                                  : () => _showLogoutDialog(context),
                              child: const Text(
                                'Đăng xuất',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : AntiphonaryBackground(
                      child: ListView(
                        padding: AppSpacing.pageInsets,
                        children: [
                          StitchEntrance(
                            child: _ProfileSummary(
                              profile: profile,
                              onEdit: () => _showEditProfileDialog(
                                context,
                                repo,
                                profile,
                              ),
                              onAvatar: _isAvatarUpdating
                                  ? null
                                  : () => _showAvatarActions(repo, profile),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sectionGap),
                          _PersonalInformation(profile: profile),
                          const SizedBox(height: AppSpacing.sectionGap),
                          _ProfileSectionHeading(
                            title: 'Kỹ năng & Thẩm định\nchuyên môn',
                            inlineAction: true,
                            action: TextButton.icon(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                              ),
                              onPressed: () => _showDeclareSkillDialog(
                                context,
                                repo,
                                profile.gender,
                              ),
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: const Text('Khai báo'),
                            ),
                          ),
                          if (skills.isLoading && skills.items.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(20),
                              child: Center(child: HarmoniaNeumeSpinner()),
                            )
                          else if (skills.errorMessage != null &&
                              skills.items.isEmpty)
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  children: [
                                    Text(
                                      skills.errorMessage!,
                                      textAlign: TextAlign.center,
                                    ),
                                    TextButton(
                                      onPressed: skillsNotifier.loadInitial,
                                      child: const Text('Thử lại'),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          else if (skills.items.isEmpty)
                            const Card(
                              child: Padding(
                                padding: EdgeInsets.all(16),
                                child: Text(
                                  'Bạn chưa khai báo kỹ năng nào.',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            )
                          else ...[
                            for (final skill in skills.items)
                              _ProfileSkillCard(
                                skill: skill,
                                onTap: () =>
                                    _showSkillDetailDialog(context, skill.id),
                              ),
                            if (skills.hasNextPage)
                              if (skills.isLoadingMore)
                                const Center(child: HarmoniaNeumeSpinner())
                              else if (skills.loadMoreErrorMessage != null)
                                Column(
                                  children: [
                                    Text(
                                      skills.loadMoreErrorMessage!,
                                      textAlign: TextAlign.center,
                                    ),
                                    TextButton(
                                      onPressed: skillsNotifier.loadMore,
                                      child: const Text('Thử lại'),
                                    ),
                                  ],
                                )
                              else
                                OutlinedButton(
                                  onPressed: skillsNotifier.loadMore,
                                  child: const Text('Tải thêm kỹ năng'),
                                ),
                          ],
                          const SizedBox(height: AppSpacing.sectionGap),
                          const _ProfileSectionHeading(
                            title: 'Cài đặt tài khoản',
                          ),
                          Card(
                            child: ListTile(
                              leading: const Icon(
                                Icons.workspace_premium_outlined,
                                color: MemberChoirStyle.wine,
                              ),
                              title: const Text('Đề cử ca trưởng của tôi'),
                              subtitle: const Text(
                                'Theo dõi đề cử đã duyệt và lịch sử đào tạo',
                              ),
                              onTap: () =>
                                  context.push('/director-nominations'),
                            ),
                          ),
                          Card(
                            child: ListTile(
                              leading: const Icon(
                                Icons.history_rounded,
                                color: MemberChoirStyle.wine,
                              ),
                              title: const Text('Lịch sử tham gia & luyện tập'),
                              subtitle: const Text(
                                'Xem lịch sử phục vụ lễ và các bản thu đã nộp',
                              ),
                              onTap: () => context.push('/profile/history'),
                            ),
                          ),
                          Card(
                            child: ListTile(
                              enabled: !busy,
                              leading: const Icon(
                                Icons.lock_reset_rounded,
                                color: MemberChoirStyle.wine,
                              ),
                              title: const Text('Đổi mật khẩu'),
                              subtitle: const Text(
                                'Cập nhật mật khẩu đăng nhập Harmonia',
                              ),
                              onTap: () => context.push('/change-password'),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.itemGap),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                            ),
                            onPressed: busy
                                ? null
                                : () => _showLogoutDialog(context),
                            child: const Text(
                              'Đăng xuất',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          );
        },
      ),
    );
  }

  void _showAvatarActions(ProfileRepository repo, MemberProfileDto profile) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Ảnh đại diện',
                      style: AppTypography.titleLarge,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    children: [
                      Stack(
                        children: [
                          Container(
                            width: 76,
                            height: 76,
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.1),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: AppColors.primary,
                                width: 2,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: profile.avatarUrl?.isNotEmpty == true
                                ? Image.network(
                                    profile.avatarUrl!,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => Icon(
                                      Icons.person_outline_rounded,
                                      color: AppColors.primary,
                                      size: 42,
                                    ),
                                  )
                                : Icon(
                                    Icons.person_outline_rounded,
                                    color: AppColors.primary,
                                    size: 42,
                                  ),
                          ),
                          if (_isAvatarUpdating)
                            Positioned.fill(
                              child: ColoredBox(
                                color: Colors.black38,
                                child: const Center(
                                  child: HarmoniaNeumeSpinner(
                                    size: 20,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              profile.fullName,
                              style: AppTypography.titleLarge.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.primary.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'Ca viên • ${profile.status.label}',
                                style: AppTypography.labelSmall.copyWith(
                                  color: AppColors.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              profile.email,
                              style: AppTypography.labelSmall.copyWith(
                                color: AppColors.muted,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 4,
                              runSpacing: 0,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                TextButton.icon(
                                  onPressed: _isAvatarUpdating
                                      ? null
                                      : () {
                                          Navigator.pop(sheetContext);
                                          _pickAndUploadAvatar(repo);
                                        },
                                  icon: const Icon(
                                    Icons.file_upload_outlined,
                                    size: 17,
                                  ),
                                  label: Text(
                                    profile.avatarUrl?.isNotEmpty == true
                                        ? 'Đổi ảnh'
                                        : 'Tải ảnh lên',
                                  ),
                                ),
                                if (profile.avatarUrl?.isNotEmpty == true)
                                  IconButton(
                                    tooltip: 'Xóa ảnh đại diện',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: _isAvatarUpdating
                                        ? null
                                        : () {
                                            Navigator.pop(sheetContext);
                                            _deleteAvatar(repo);
                                          },
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 19,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileSummary extends StatelessWidget {
  const _ProfileSummary({
    required this.profile,
    required this.onEdit,
    required this.onAvatar,
  });

  final MemberProfileDto profile;
  final VoidCallback onEdit;
  final VoidCallback? onAvatar;

  @override
  Widget build(BuildContext context) {
    final active = profile.status == MemberStatus.active;
    final foreground = active ? AppColors.statusSuccess : AppColors.body;
    final name = profile.fullName.trim();
    final fallback = Center(
      child: Text(
        name.isEmpty ? 'H' : name.characters.first.toUpperCase(),
        style: AppTypography.headlineSmall.copyWith(
          color: MemberChoirStyle.wine,
        ),
      ),
    );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Row(
              spacing: 12,
              children: [
                InkWell(
                  onTap: onAvatar,
                  customBorder: const CircleBorder(),
                  child: Container(
                    width: 76,
                    height: 76,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: MemberChoirStyle.blush,
                      border: Border.all(
                        color: MemberChoirStyle.gold,
                        width: 2,
                      ),
                    ),
                    child: profile.avatarUrl?.trim().isNotEmpty == true
                        ? Image.network(
                            profile.avatarUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => fallback,
                          )
                        : fallback,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 5,
                    children: [
                      _ProfileBadge(
                        label: profile.status.label,
                        color: foreground,
                        fill: active
                            ? AppColors.statusSuccessSoft
                            : MemberChoirStyle.paper,
                        icon: active
                            ? Icons.check_circle_outline_rounded
                            : Icons.info_outline,
                      ),
                      Text(
                        profile.fullName,
                        style: AppTypography.headlineSmall.copyWith(
                          color: MemberChoirStyle.ink,
                        ),
                      ),
                      Text(
                        'Ngày tham gia: ${profile.joinedDate.trim().isEmpty ? 'Chưa cập nhật' : profile.joinedDate}',
                        style: AppTypography.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            OutlinedButton(
              style: _profileActionButtonStyle,
              onPressed: onEdit,
              child: const Text(
                'Chỉnh sửa thông tin cá nhân',
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PersonalInformation extends StatelessWidget {
  const _PersonalInformation({required this.profile});

  final MemberProfileDto profile;

  @override
  Widget build(BuildContext context) {
    final fields = [
      (Icons.email_outlined, 'Email', profile.email),
      (Icons.badge_outlined, 'Tên thánh', profile.saintName),
      (Icons.phone_outlined, 'Số điện thoại', profile.phone),
      (
        Icons.calendar_today_outlined,
        'Ngày sinh',
        formatProfileDateOfBirthDisplay(profile.dateOfBirth),
      ),
      (Icons.person_outline, 'Giới tính', profile.gender?.label),
      (
        Icons.groups_outlined,
        'Ca đoàn',
        switch (profile.choirNames) {
          null => 'Chưa xác minh được ca đoàn',
          [] => 'Chưa tham gia ca đoàn',
          final names => names.join(' · '),
        },
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _ProfileSectionHeading(title: 'Thông tin cá nhân'),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Column(
              children: [
                for (final (index, (icon, label, value)) in fields.indexed) ...[
                  if (index > 0)
                    const Divider(height: 1, color: MemberChoirStyle.border),
                  _buildField(icon, label, value),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildField(IconData icon, String label, String? value) {
    final isEmail = icon == Icons.email_outlined;
    final hasValue = value?.trim().isNotEmpty == true;
    final valueText = Text(
      hasValue ? value! : 'Chưa cập nhật',
      maxLines: isEmail ? 1 : null,
      overflow: isEmail ? TextOverflow.ellipsis : null,
      textAlign: TextAlign.end,
      style: AppTypography.labelMedium.copyWith(
        color: AppColors.onSurface,
        fontWeight: FontWeight.w600,
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        spacing: 10,
        children: [
          Icon(icon, size: 18, color: MemberChoirStyle.accent),
          Expanded(
            flex: isEmail ? 1 : 2,
            child: Text(
              label,
              style: AppTypography.labelMedium.copyWith(
                color: const Color(0xFF615558),
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: isEmail && hasValue
                ? Tooltip(
                    message: value!,
                    excludeFromSemantics: true,
                    child: valueText,
                  )
                : valueText,
          ),
        ],
      ),
    );
  }
}

class _ProfileSectionHeading extends StatelessWidget {
  const _ProfileSectionHeading({
    required this.title,
    this.action,
    this.inlineAction = false,
  });

  final String title;
  final Widget? action;
  final bool inlineAction;

  @override
  Widget build(BuildContext context) {
    final heading = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: inlineAction
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      spacing: 8,
      children: [
        Flexible(
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: AppTypography.titleLarge.copyWith(
                color: MemberChoirStyle.ink,
              ),
            ),
          ),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: inlineAction
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              spacing: 8,
              children: [
                Expanded(flex: 3, child: heading),
                if (action case final button?) Flexible(flex: 2, child: button),
              ],
            )
          : OverflowBar(
              spacing: 8,
              overflowSpacing: 4,
              alignment: MainAxisAlignment.spaceBetween,
              children: [heading, ?action],
            ),
    );
  }
}

class _ProfileBadge extends StatelessWidget {
  const _ProfileBadge({
    required this.label,
    required this.color,
    required this.fill,
    required this.icon,
  });

  final String label;
  final Color color, fill;
  final IconData icon;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 5,
        children: [
          Icon(icon, size: 13, color: color),
          Flexible(
            child: Text(
              label,
              style: AppTypography.labelSmall.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

(Color, Color, IconData) _skillStatusAppearance(SkillApprovalStatus status) =>
    switch (status) {
      SkillApprovalStatus.approved => (
        AppColors.statusSuccess,
        AppColors.statusSuccessSoft,
        Icons.check_circle_outline,
      ),
      SkillApprovalStatus.pending => (
        AppColors.statusWarning,
        AppColors.statusWarningSoft,
        Icons.hourglass_top_rounded,
      ),
      SkillApprovalStatus.rejected || SkillApprovalStatus.revoked => (
        AppColors.statusDanger,
        AppColors.statusDangerSoft,
        Icons.info_outline,
      ),
      SkillApprovalStatus.unknown => (
        AppColors.muted,
        AppColors.surfaceContainerLow,
        Icons.help_outline,
      ),
    };

class _ProfileSkillCard extends StatelessWidget {
  const _ProfileSkillCard({required this.skill, required this.onTap});

  final MemberSkill skill;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (color, fill, icon) = _skillStatusAppearance(skill.status);
    final isRevoked = skill.status == SkillApprovalStatus.revoked;
    final statusDate = isRevoked ? skill.revokedAt : skill.approvedAt;
    final reason = (isRevoked ? skill.revokeReason : skill.rejectReason)
        ?.trim();
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              const CircleAvatar(
                backgroundColor: MemberChoirStyle.paper,
                foregroundColor: MemberChoirStyle.wine,
                child: Icon(Icons.music_note_rounded, size: 20),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    Text(skill.name, style: AppTypography.titleMedium),
                    Text(skill.categoryName, style: AppTypography.bodySmall),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _ProfileBadge(
                          label: skill.status.label,
                          color: color,
                          fill: fill,
                          icon: icon,
                        ),
                        if (statusDate case final date?)
                          Text(
                            DateFormat('dd/MM/yyyy').format(date),
                            style: AppTypography.labelSmall,
                          ),
                      ],
                    ),
                    if ((isRevoked ||
                            skill.status == SkillApprovalStatus.rejected) &&
                        reason != null &&
                        reason.isNotEmpty)
                      Text(
                        '${isRevoked ? 'Lý do thu hồi' : 'Lý do từ chối'}: $reason',
                        style: AppTypography.bodySmall.copyWith(color: color),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
