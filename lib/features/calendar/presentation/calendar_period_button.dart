import 'package:flutter/material.dart';

import '../../../app/theme/app_colors.dart';

class CalendarPeriodButton extends StatelessWidget {
  const CalendarPeriodButton({
    super.key,
    required this.isPrevious,
    required this.tooltip,
    required this.onPressed,
  });

  final bool isPrevious;
  final String tooltip;
  final VoidCallback? onPressed;

  static final _style = IconButton.styleFrom(
    foregroundColor: AppColors.primary,
    hoverColor: AppColors.primarySoft,
    highlightColor: AppColors.primarySoft,
    minimumSize: const Size(38, 38),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
  );

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    style: _style,
    icon: Icon(
      isPrevious ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
      size: 20,
    ),
  );
}
