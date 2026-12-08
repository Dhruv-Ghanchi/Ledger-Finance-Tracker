import 'dart:math' as math;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/network/api_client.dart';
import '../../core/providers/data_providers.dart';
import '../../core/utils/app_fonts.dart';
import '../../core/utils/motion.dart';
import '../../core/widgets/luxury_sheet.dart';
import '../../core/widgets/luxury_controls.dart';
import '../../core/utils/snackbar_utils.dart';
import '../../core/utils/formatters.dart';

class AddDebtSheet extends ConsumerStatefulWidget {
  final Map<String, dynamic>? editingDebt;

  const AddDebtSheet({super.key, this.editingDebt});

  @override
  ConsumerState<AddDebtSheet> createState() => _AddDebtSheetState();
}

class _AddDebtSheetState extends ConsumerState<AddDebtSheet>
    with SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  late String type;
  final personController = TextEditingController();
  final amountController = TextEditingController();
  final noteController = TextEditingController();
  DateTime selectedDate = DateTime.now();
  bool isBusy = false;
  bool isSuccess = false;
  late final AnimationController _shakeCtrl;

  List<Object?> _snapshot() => [type, personController.text, amountController.text, noteController.text, selectedDate.toIso8601String()];
  late final List<Object?> _initialSnapshot;
  bool _hasUnsavedChanges() => !listEquals(_snapshot(), _initialSnapshot);

  @override
  void initState() {
    super.initState();
    _shakeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    );
    if (widget.editingDebt != null) {
      type = widget.editingDebt!['type'];
      personController.text = widget.editingDebt!['person_name'];
      amountController.text = amountInputText(widget.editingDebt!['amount']);
      noteController.text = widget.editingDebt!['note'] ?? '';
      selectedDate = DateTime.parse(widget.editingDebt!['expected_date']);
    } else {
      type = 'to_collect';
    }
    _initialSnapshot = _snapshot();
  }

  @override
  void dispose() {
    _shakeCtrl.dispose();
    personController.dispose();
    amountController.dispose();
    noteController.dispose();
    super.dispose();
  }

  Future<void> _selectDate() async {
    AppHaptics.tap(context);
    final picked = await showDatePicker(
      context: context,
      initialDate: selectedDate,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
    );
    if (picked != null) {
      setState(() => selectedDate = picked);
    }
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      if (!AppMotion.reduced(context)) {
        _shakeCtrl.forward(from: 0);
      }
      return;
    }
    final amount = double.tryParse(amountController.text)!;

    setState(() => isBusy = true);
    try {
      final dio = ref.read(apiClientProvider);
      final payload = {
        'person_name': personController.text.trim(),
        'type': type,
        'amount': amount,
        'expected_date': selectedDate.toIso8601String().split('T').first,
        'note': noteController.text,
      };

      if (widget.editingDebt != null) {
        await dio.put('/debts/${widget.editingDebt!['id']}', data: payload);
      } else {
        await dio.post('/debts', data: payload);
      }

      if (!mounted) return;
      AppHaptics.success(context);
      setState(() {
        isBusy = false;
        isSuccess = true;
      });
      if (!AppMotion.reduced(context)) {
        await Future.delayed(const Duration(milliseconds: 200));
      }
      if (!mounted) return;

      bumpDataRefresh(ref);
      showSuccessSnackbar(context, widget.editingDebt != null ? 'IOU updated' : 'IOU added');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          isBusy = false;
          isSuccess = false;
        });
        showApiErrorSnackbar(context, e, fallback: 'Failed to save IOU');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final typeAccentColor = type == 'to_collect' ? const Color(0xFF0F52BA) : const Color(0xFFF59E0B);
    // Amber text on white fails contrast; text uses the darker amber.
    final typeTextColor = type == 'to_collect' ? const Color(0xFF0F52BA) : const Color(0xFFB45309);
    final reduced = AppMotion.reduced(context);

    return LuxuryBottomSheet(
      hasUnsavedChanges: _hasUnsavedChanges,
      accentEdgeColor: typeAccentColor,
      child: AnimatedBuilder(
        animation: _shakeCtrl,
        builder: (context, child) {
          final dx = reduced ? 0.0 : math.sin(_shakeCtrl.value * math.pi * 4) * 6.0 * (1 - _shakeCtrl.value);
          return Transform.translate(offset: Offset(dx, 0), child: child);
        },
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LuxurySheetHeader(
                title: widget.editingDebt != null ? 'Edit IOU' : 'New IOU',
                subtitle: 'Log money you owe or are owed.',
              ),
              const SizedBox(height: 20),

              LuxurySegmentedToggle<String>(
                value: type,
                items: [
                  LuxurySegmentItem(value: 'to_collect', label: 'To Collect', selectedColor: const Color(0xFF0F52BA)),
                  LuxurySegmentItem(value: 'to_pay', label: 'To Pay', selectedColor: const Color(0xFFB45309)),
                ],
                onChanged: (val) => setState(() => type = val),
              ),
              const SizedBox(height: 20),

              const Text('Person or Entity', style: TextStyle(fontSize: 12, color: Color(0xFF64646A), fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              TextFormField(
                controller: personController,
                autofocus: widget.editingDebt == null,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter who this IOU is with' : null,
                decoration: InputDecoration(
                  hintText: 'Who owes you / you owe?',
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE2E2E5))),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE2E2E5))),
                ),
              ),
              const SizedBox(height: 16),

              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 1,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Amount', style: TextStyle(fontSize: 12, color: Color(0xFF64646A), fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        TextFormField(
                          controller: amountController,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          textInputAction: TextInputAction.next,
                          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))],
                          validator: (v) {
                            final a = double.tryParse(v ?? '');
                            return (a == null || a <= 0) ? 'Enter an amount above zero' : null;
                          },
                          style: TextStyle(
                            fontFamily: AppFonts.mono,
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                            color: typeTextColor,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                          decoration: InputDecoration(
                            prefixText: '₹ ',
                            prefixStyle: TextStyle(
                              fontFamily: AppFonts.mono,
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                              color: typeTextColor,
                            ),
                            errorMaxLines: 2,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                            filled: true,
                            fillColor: Colors.white,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE2E2E5))),
                            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE2E2E5))),
                            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: typeAccentColor, width: 2)),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 1,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Expected Date', style: TextStyle(fontSize: 12, color: Color(0xFF64646A), fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        Semantics(
                          button: true,
                          label: 'Expected date, ${DateFormat('d MMMM yyyy').format(selectedDate)}. Tap to change',
                          excludeSemantics: true,
                          child: InkWell(
                            onTap: _selectDate,
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              height: 64,
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: const Color(0xFFE2E2E5)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.calendar_today, size: 16, color: Color(0xFF64646A)),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      DateFormat('dd MMM yyyy').format(selectedDate),
                                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, fontFeatures: [FontFeature.tabularFigures()]),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              const Text('Note (Optional)', style: TextStyle(fontSize: 12, color: Color(0xFF64646A), fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              TextField(
                controller: noteController,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) {
                  if (!isBusy) _save();
                },
                decoration: InputDecoration(
                  hintText: 'Add a note...',
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE2E2E5))),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE2E2E5))),
                ),
              ),
              const SizedBox(height: 28),

              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.maybePop(context),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        side: const BorderSide(color: Color(0xFFE2E2E5)),
                      ),
                      child: const Text('Cancel', style: TextStyle(color: Color(0xFF18181B), fontWeight: FontWeight.bold)),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: LuxuryPrimaryButton(
                      onPressed: _save,
                      isBusy: isBusy,
                      isSuccess: isSuccess,
                      text: widget.editingDebt != null ? 'Update IOU' : 'Add IOU',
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
