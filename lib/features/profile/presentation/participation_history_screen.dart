import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/widgets/harmonia_refresh_indicator.dart';
import '../../../app/widgets/harmonia_svg_art.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../app/widgets/app_page_header.dart';
import '../../../app/widgets/member_choir_visuals.dart';
import '../../../core/errors/error_messages.dart';
import '../../calendar/data/liturgical_models.dart';
import '../../lookups/data/lookup_dto.dart';
import '../../lookups/data/lookups_api_service.dart';
import '../../practice/presentation/practice_history_screen.dart';
import '../data/profile_repository.dart';

class ParticipationHistoryScreen extends StatelessWidget {
  const ParticipationHistoryScreen({super.key});

  @override
  Widget build(BuildContext context) => Theme(
    data: MemberChoirStyle.theme(context),
    child: const DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppPageHeader(
          gradient: MemberChoirStyle.header,
          titleFontFamily: MemberChoirStyle.displayFont,
          title: Text(
            'Lịch sử tham gia & luyện tập',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              Material(
                color: AppColors.surface,
                child: TabBar(
                  tabs: [
                    Tab(text: 'Tham gia'),
                    Tab(text: 'Bản thu'),
                  ],
                ),
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _ParticipationHistoryContent(),
                    PracticeHistoryContent(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ParticipationHistoryContent extends ConsumerStatefulWidget {
  const _ParticipationHistoryContent();

  @override
  ConsumerState<_ParticipationHistoryContent> createState() =>
      _ParticipationHistoryContentState();
}

class _ParticipationHistoryContentState
    extends ConsumerState<_ParticipationHistoryContent>
    with AutomaticKeepAliveClientMixin {
  String? _selectedSeasonId;
  DateTime? _fromDate;
  DateTime? _toDate;
  int _currentPage = 1;
  final int _pageSize = 20;

  bool _isLoading = false;
  String? _errorMessage;
  List<ParticipationHistoryDto> _items = [];
  bool _hasNextPage = false;

  List<LiturgicalSeasonDto> _seasons = [];

  int _requestGen = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loadSeasons();
    _loadHistory(reset: true);
  }

  Future<void> _loadSeasons() async {
    try {
      final lookupService = ref.read(lookupsApiServiceProvider);
      final seasons = await lookupService.getLiturgicalSeasons();
      if (mounted) {
        setState(() {
          _seasons = seasons;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadHistory({bool reset = false}) async {
    final gen = ++_requestGen;
    final targetPage = reset ? 1 : _currentPage + 1;
    final seasonSnapshot = _selectedSeasonId;
    final fromDateSnapshot = _fromDate;
    final toDateSnapshot = _toDate;

    if (reset) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    } else {
      setState(() => _isLoading = true);
    }

    try {
      final repo = ref.read(profileRepositoryProvider);
      final fromDateStr = fromDateSnapshot != null
          ? DateFormat('yyyy-MM-dd').format(fromDateSnapshot)
          : null;
      final toDateStr = toDateSnapshot != null
          ? DateFormat('yyyy-MM-dd').format(toDateSnapshot)
          : null;

      final result = await repo.getParticipationHistory(
        liturgicalSeasonId: seasonSnapshot,
        fromDate: fromDateStr,
        toDate: toDateStr,
        pageNumber: targetPage,
        pageSize: _pageSize,
      );

      if (!mounted || gen != _requestGen) return;

      setState(() {
        _currentPage = targetPage;
        if (reset) {
          _items = result.items;
        } else {
          final existingIds = _items.map((e) => e.eventId).toSet();
          final newItems = result.items
              .where((e) => !existingIds.contains(e.eventId))
              .toList();
          _items = [..._items, ...newItems];
        }
        _hasNextPage = result.hasNextPage;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || gen != _requestGen) return;
      setState(() {
        _errorMessage = ErrorMessages.forException(
          e,
          defaultMessage: 'Không thể tải lịch sử tham gia. Vui lòng thử lại.',
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _selectDateRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      initialDateRange: _fromDate != null && _toDate != null
          ? DateTimeRange(start: _fromDate!, end: _toDate!)
          : null,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: AppColors.primary,
              onPrimary: AppColors.onPrimary,
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      setState(() {
        _fromDate = picked.start;
        _toDate = picked.end;
      });
      _loadHistory(reset: true);
    }
  }

  void _clearFilters() {
    setState(() {
      _selectedSeasonId = null;
      _fromDate = null;
      _toDate = null;
    });
    _loadHistory(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      children: [
        // Filter Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          color: AppColors.surface,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Mùa phụng vụ', style: AppTypography.labelLarge),
              const SizedBox(height: 6),
              Row(
                children: [
                  // Season dropdown
                  Expanded(
                    child: DropdownButtonFormField<String?>(
                      icon: MemberChoirStyle.choiceIcon,
                      iconEnabledColor: MemberChoirStyle.wine,
                      initialValue: _selectedSeasonId,
                      isExpanded: true,
                      decoration: MemberChoirStyle.choiceDecoration(
                        InputDecoration(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('Tất cả các mùa'),
                        ),
                        ..._seasons.map(
                          (s) => DropdownMenuItem<String?>(
                            value: s.id,
                            child: Text(
                              s.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (val) {
                        setState(() => _selectedSeasonId = val);
                        _loadHistory(reset: true);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Date range button
                  IconButton.outlined(
                    tooltip: 'Chọn khoảng ngày',
                    icon: Icon(
                      Icons.calendar_month_rounded,
                      color: (_fromDate != null || _toDate != null)
                          ? AppColors.primary
                          : AppColors.muted,
                    ),
                    onPressed: _selectDateRange,
                  ),
                  if (_selectedSeasonId != null ||
                      _fromDate != null ||
                      _toDate != null)
                    IconButton(
                      tooltip: 'Xóa bộ lọc',
                      icon: const Icon(Icons.clear_rounded),
                      onPressed: _clearFilters,
                    ),
                ],
              ),
              if (_fromDate != null && _toDate != null) ...[
                const SizedBox(height: 6),
                Text(
                  'Từ ${DateFormat('dd/MM/yyyy').format(_fromDate!)} đến ${DateFormat('dd/MM/yyyy').format(_toDate!)}',
                  style: AppTypography.labelSmall.copyWith(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),

        // Content List
        Expanded(
          child: Builder(
            builder: (context) {
              if (_isLoading && _items.isEmpty) {
                return const Center(
                  child: HarmoniaNeumeSpinner(color: AppColors.primary),
                );
              }

              if (_errorMessage != null && _items.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          size: 48,
                          color: AppColors.statusDanger,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _errorMessage!,
                          style: AppTypography.bodyMedium,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: () => _loadHistory(reset: true),
                          child: const Text('Thử lại'),
                        ),
                      ],
                    ),
                  ),
                );
              }

              if (_items.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.history_rounded,
                          size: 56,
                          color: AppColors.muted.withValues(alpha: 0.5),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Chưa có dữ liệu lịch sử tham gia',
                          style: AppTypography.titleMedium.copyWith(
                            color: AppColors.muted,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Lịch sử chỉ ghi nhận các sự kiện đã diễn ra mà bạn đã xác nhận tham gia hoặc có trong danh sách phục vụ.',
                          style: AppTypography.bodySmall.copyWith(
                            color: AppColors.muted,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                );
              }

              return HarmoniaRefreshIndicator(
                onRefresh: () => _loadHistory(reset: true),
                color: AppColors.primary,
                child: ListView.separated(
                  padding: AppSpacing.pageInsets,
                  itemCount: _items.length + (_hasNextPage ? 1 : 0),
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: AppSpacing.itemGap),
                  itemBuilder: (context, index) {
                    if (index == _items.length) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: ElevatedButton.icon(
                            onPressed: _isLoading
                                ? null
                                : () => _loadHistory(reset: false),
                            icon: _isLoading
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: HarmoniaNeumeSpinner(size: 20),
                                  )
                                : null,
                            label: const Text('Tải thêm sự kiện'),
                          ),
                        ),
                      );
                    }

                    final item = _items[index];
                    final title = item.title.trim();
                    final eventDate = DateTime.tryParse(item.eventDate);
                    final response = ParticipationStatus.fromWire(
                      item.participationStatus,
                    );
                    final rehearsalsPercent = item.rehearsalsHeld > 0
                        ? (item.rehearsalsAttended / item.rehearsalsHeld * 100)
                              .round()
                        : null;
                    final assignmentsPercent = item.assignmentsTotal > 0
                        ? (item.assignmentsPassed / item.assignmentsTotal * 100)
                              .round()
                        : null;

                    return Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: MemberChoirStyle.buttonBorder,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: double.infinity,
                              child: Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  if (item.liturgicalSeasonName != null &&
                                      item
                                          .liturgicalSeasonName!
                                          .isNotEmpty) ...[
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.primary.withValues(
                                          alpha: 0.1,
                                        ),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        item.liturgicalSeasonName!,
                                        style: AppTypography.labelSmall
                                            .copyWith(
                                              color: AppColors.primary,
                                              fontWeight: FontWeight.bold,
                                            ),
                                      ),
                                    ),
                                  ],
                                  Text(
                                    eventDate == null
                                        ? item.eventDate
                                        : DateFormat('dd/MM/yyyy')
                                              .format(eventDate),
                                    style: AppTypography.labelSmall.copyWith(
                                      color: AppColors.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              title.isEmpty ? 'Sự kiện phụng vụ' : title,
                              style: AppTypography.titleMedium.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (response != ParticipationStatus.unknown) ...[
                              const SizedBox(height: 6),
                              Text(
                                'Phản hồi: ${response.label}',
                                style: AppTypography.bodySmall,
                              ),
                            ],
                            if (item.servedSkills.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  const Icon(
                                    Icons.mic_rounded,
                                    size: 16,
                                    color: AppColors.secondary,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'Bè / Kỹ năng phục vụ: ${item.servedSkills.join(', ')}',
                                      style: AppTypography.bodySmall.copyWith(
                                        color: AppColors.secondary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 12),
                            const Divider(height: 1),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: _buildMetricTile(
                                    icon: Icons.groups_rounded,
                                    label: 'Điểm danh buổi tập',
                                    value: rehearsalsPercent == null
                                        ? 'Chưa có buổi tập'
                                        : '${item.rehearsalsAttended}/${item.rehearsalsHeld}',
                                    percent: rehearsalsPercent,
                                  ),
                                ),
                                Container(
                                  width: 1,
                                  height: 36,
                                  color: AppColors.border,
                                ),
                                Expanded(
                                  child: _buildMetricTile(
                                    icon: Icons.check_circle_outline_rounded,
                                    label: 'Bài tập đạt',
                                    value: assignmentsPercent == null
                                        ? 'Chưa có bài tập'
                                        : '${item.assignmentsPassed}/${item.assignmentsTotal}',
                                    percent: assignmentsPercent,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildMetricTile({
    required IconData icon,
    required String label,
    required String value,
    int? percent,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Icon(icon, size: 20, color: AppColors.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: AppTypography.labelSmall.copyWith(
                    color: AppColors.muted,
                  ),
                ),
                Wrap(
                  spacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      value,
                      style: AppTypography.titleMedium.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (percent != null)
                      Text(
                        '($percent%)',
                        style: AppTypography.labelSmall.copyWith(
                          color: percent >= 80
                              ? AppColors.statusSuccess
                              : AppColors.statusWarning,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
