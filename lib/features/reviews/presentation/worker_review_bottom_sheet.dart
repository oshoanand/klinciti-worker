import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exceptions.dart';
import '../data/review_models.dart';
import '../providers/review_provider.dart';

Future<bool> showWorkerReviewSheet(
  BuildContext context, {
  required String jobId,
  String? customerName,
  JobReviewModel? existingReview,
  bool requireCommentOnLowRating = true,
  int autoFlagMaxRating = 2,
}) async {
  final res = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => WorkerReviewBottomSheet(
      jobId: jobId,
      customerName: customerName,
      existingReview: existingReview,
      requireCommentOnLowRating: requireCommentOnLowRating,
      autoFlagMaxRating: autoFlagMaxRating,
    ),
  );
  return res == true;
}

class WorkerReviewBottomSheet extends ConsumerStatefulWidget {
  final String jobId;
  final String? customerName;
  final JobReviewModel? existingReview;
  final bool requireCommentOnLowRating;
  final int autoFlagMaxRating;

  const WorkerReviewBottomSheet({
    super.key,
    required this.jobId,
    this.customerName,
    this.existingReview,
    required this.requireCommentOnLowRating,
    required this.autoFlagMaxRating,
  });

  @override
  ConsumerState<WorkerReviewBottomSheet> createState() =>
      _WorkerReviewBottomSheetState();
}

class _WorkerReviewBottomSheetState
    extends ConsumerState<WorkerReviewBottomSheet> {
  late final TextEditingController _commentCtrl;
  late final Set<String> _selectedTags;
  late int _rating;

  bool _submitting = false;
  String? _errorText;

  bool get _isEditMode => widget.existingReview != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingReview;
    _rating = existing?.rating ?? 5;
    _selectedTags = {...(existing?.tags ?? const <String>[])};
    _commentCtrl = TextEditingController(text: existing?.comment ?? '');
  }

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  List<ReviewTagOption> get _availableTags => kWorkerToCustomerTags
      .where((t) => _rating >= 4 ? !t.isNegative : t.isNegative)
      .toList();

  Future<void> _submit() async {
    if (_submitting) return;
    FocusScope.of(context).unfocus();

    if (widget.requireCommentOnLowRating &&
        _rating <= widget.autoFlagMaxRating &&
        _selectedTags.isEmpty &&
        _commentCtrl.text.trim().length < 5) {
      setState(
        () => _errorText = 'При низкой оценке выберите причину или напишите короткий комментарий',
      );
      return;
    }

    setState(() {
      _submitting = true;
      _errorText = null;
    });

    try {
      final ctrl = ref.read(reviewControllerProvider);
      final msg = _isEditMode
          ? await ctrl.editReview(
              reviewId: widget.existingReview!.id,
              jobId: widget.jobId,
              rating: _rating,
              tags: _selectedTags.toList(),
              comment: _commentCtrl.text,
            )
          : await ctrl.submitReview(
              jobId: widget.jobId,
              rating: _rating,
              tags: _selectedTags.toList(),
              comment: _commentCtrl.text,
            );

      if (!mounted) return;
      Navigator.pop(context, true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: const Color(0xFF059669)),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _errorText = ApiException.fromDioException(e).message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.customerName?.trim();
    final title = _isEditMode
        ? 'Редактировать оценку заказчика'
        : (name != null && name.isNotEmpty
              ? 'Оцените заказчика: $name'
              : 'Оцените заказчика');

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.viewInsetsOf(context).bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.x),
                  onPressed: _submitting ? null : () => Navigator.pop(context),
                ),
              ],
            ),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Row(
                children: [
                  Icon(LucideIcons.eye_off, size: 15, color: Color(0xFF475569)),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Приватная оценка: клиент не видит ваш текст. Она помогает другим мастерам и службе безопасности.',
                      style: TextStyle(
                        fontSize: 12,
                        color: Color(0xFF475569),
                        height: 1.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(5, (index) {
                final starValue = index + 1;
                final filled = starValue <= _rating;
                return IconButton(
                  iconSize: 40,
                  onPressed: _submitting
                      ? null
                      : () {
                          final prevPos = _rating >= 4;
                          final nextPos = starValue >= 4;
                          setState(() {
                            _rating = starValue;
                            if (prevPos != nextPos) _selectedTags.clear();
                            _errorText = null;
                          });
                        },
                  icon: Icon(
                    filled ? Icons.star_rounded : Icons.star_outline_rounded,
                    color: filled
                        ? const Color(0xFFF59E0B)
                        : const Color(0xFFCBD5E1),
                  ),
                );
              }),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _availableTags.map((tag) {
                final selected = _selectedTags.contains(tag.code);
                return FilterChip(
                  label: Text(tag.label),
                  selected: selected,
                  selectedColor: tag.isNegative
                      ? const Color(0xFFFEE2E2)
                      : const Color(0xFF0F172A),
                  labelStyle: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: selected
                        ? (tag.isNegative
                              ? const Color(0xFF991B1B)
                              : Colors.white)
                        : const Color(0xFF334155),
                  ),
                  onSelected: _submitting
                      ? null
                      : (on) => setState(() {
                          on
                              ? _selectedTags.add(tag.code)
                              : _selectedTags.remove(tag.code);
                          _errorText = null;
                        }),
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _commentCtrl,
              maxLines: 3,
              maxLength: 1000,
              enabled: !_submitting,
              decoration: InputDecoration(
                labelText: _rating <= widget.autoFlagMaxRating
                    ? 'Опишите проблему (видит только поддержка и мастера)'
                    : 'Комментарий о заказчике (необязательно)',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 8),
              Text(
                _errorText!,
                style: const TextStyle(
                  color: Color(0xFFDC2626),
                  fontSize: 12.5,
                ),
              ),
            ],
            const SizedBox(height: 14),
            SizedBox(
              height: 48,
              child: FilledButton(
                onPressed: _submitting ? null : _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF0F172A),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: _submitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                    : Text(
                        _isEditMode
                            ? 'Сохранить изменения'
                            : 'Отправить оценку',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
