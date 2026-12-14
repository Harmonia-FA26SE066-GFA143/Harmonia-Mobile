import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../practice/data/practice_models.dart';
import '../data/staff_operations_api.dart' show Choice;
import '../data/staff_practice_providers.dart';
import 'staff_ops_widgets.dart';

class StaffPracticePassageFields extends ConsumerStatefulWidget {
  const StaffPracticePassageFields({
    super.key,
    required this.scores,
    required this.enabled,
    required this.onSaved,
    this.initialPassage,
    this.initialRevision,
  });

  final List<Choice> scores;
  final bool enabled;
  final PracticePassage? initialPassage;
  final int? initialRevision;
  final void Function(PracticePassage?, bool referenceChanged) onSaved;

  @override
  ConsumerState<StaffPracticePassageFields> createState() =>
      _StaffPracticePassageFieldsState();
}

class _StaffPracticePassageFieldsState
    extends ConsumerState<StaffPracticePassageFields> {
  late final _from = TextEditingController(
    text: widget.initialPassage?.fromMeasure.toString(),
  );
  late final _to = TextEditingController(
    text: widget.initialPassage?.toMeasure.toString(),
  );
  late String _scoreId =
      widget.initialPassage?.referenceMaterialId ?? widget.scores.first.id;

  @override
  void didUpdateWidget(StaffPracticePassageFields oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.scores.any((score) => score.id == _scoreId)) {
      _scoreId = widget.scores.first.id;
      _from.clear();
      _to.clear();
    }
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  PracticePassage? get _passage {
    final from = int.tryParse(_from.text.trim());
    final to = int.tryParse(_to.text.trim());
    if (from == null || to == null || from < 1 || to < from) return null;
    return (fromMeasure: from, toMeasure: to, referenceMaterialId: _scoreId);
  }

  @override
  Widget build(BuildContext context) {
    final provider = staffPracticeScoreOutlineProvider(_scoreId);
    final outline = ref.watch(provider);
    final count = outline.asData?.value.measureCount;
    final revision = outline.asData?.value.revision;
    final referenceChanged =
        _scoreId == widget.initialPassage?.referenceMaterialId &&
        widget.initialRevision != null &&
        revision != null &&
        revision != widget.initialRevision;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (widget.scores.length > 1)
          OpsChoiceField(
            label: 'Bản nhạc của đoạn tập',
            options: widget.scores,
            value: _scoreId,
            onChanged: widget.enabled
                ? (id) {
                    if (id == null || id == _scoreId) return;
                    setState(() => _scoreId = id);
                  }
                : null,
          ),
        TextFormField(
          controller: _from,
          enabled: widget.enabled,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
            labelText: 'Đoạn tập từ ô nhịp',
            hintText: 'Cả bài',
          ),
          validator: (_) {
            if (_from.text.isEmpty && _to.text.isEmpty) return null;
            final passage = _passage;
            if (passage == null) {
              return 'Nhập đủ hai ô nhịp theo thứ tự tăng dần.';
            }
            if (passage == widget.initialPassage && !referenceChanged) {
              return null;
            }
            if (count == null || count == 0) {
              return 'Cần đọc được số ô nhịp trước khi lưu đoạn tập.';
            }
            return passage.toMeasure > count
                ? 'Chọn ô nhịp từ 1 đến $count.'
                : null;
          },
          onSaved: (_) => widget.onSaved(_passage, referenceChanged),
        ),
        TextFormField(
          controller: _to,
          enabled: widget.enabled,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
            labelText: 'Đến ô nhịp',
            hintText: 'Cả bài',
          ),
        ),
        Text(switch (count) {
          0 => 'Bản nhạc chưa có thông tin ô nhịp.',
          final total? => 'Có $total ô nhịp. Để trống cả hai ô nếu tập cả bài.',
          null => 'Để trống cả hai ô nếu tập cả bài.',
        }),
        if (outline.hasError)
          TextButton(
            onPressed: widget.enabled ? () => ref.invalidate(provider) : null,
            child: const Text('Đọc lại số ô nhịp'),
          ),
        if (referenceChanged)
          const Text(
            'Bản nhạc đã được thay. Kiểm tra lại các ô nhịp rồi lưu để chấm theo bản mới.',
          ),
      ],
    );
  }
}
