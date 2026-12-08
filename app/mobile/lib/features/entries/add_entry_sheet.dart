import 'dart:math' as math;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/network/api_client.dart';
import '../../core/providers/data_providers.dart';
import '../../core/providers/workspace_provider.dart';
import '../../core/providers/auth_provider.dart';
import '../../core/utils/app_fonts.dart';
import '../../core/utils/fy.dart';
import '../../core/utils/motion.dart';
import '../../core/utils/premium.dart';
import '../../core/widgets/luxury_sheet.dart';
import '../../core/widgets/luxury_controls.dart';
import '../../core/utils/snackbar_utils.dart';
import '../../core/utils/formatters.dart';

/// Formats raw decimal digits with live Indian lakh/crore grouping (1,00,000.50)
/// while enforcing up to 2 decimal places.
class _IndianAmountFormatter extends TextInputFormatter {
  static String formatRaw(String raw) {
    if (raw.isEmpty) return '';
    final hasDot = raw.contains('.');
    final parts = raw.split('.');
    final intPart = parts[0];
    final decPart = parts.length > 1 ? parts[1] : '';
    final formattedInt = intPart.isEmpty
        ? '0'
        : NumberFormat('#,##,##0', 'en_IN').format(int.parse(intPart));
    return hasDot ? '$formattedInt.$decPart' : formattedInt;
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final cleaned = newValue.text.replaceAll(',', '');
    if (cleaned.isEmpty) {
      return const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }
    if (!RegExp(r'^\d*\.?\d{0,2}$').hasMatch(cleaned)) {
      return oldValue;
    }
    final formatted = formatRaw(cleaned);
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}

class AddEntrySheet extends ConsumerStatefulWidget {
  final Map<String, dynamic>? editingEntry;

  const AddEntrySheet({super.key, this.editingEntry});

  @override
  ConsumerState<AddEntrySheet> createState() => _AddEntrySheetState();
}

class _AddEntrySheetState extends ConsumerState<AddEntrySheet>
    with SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  late String scope;
  late String type;
  final amountController = TextEditingController();
  final noteController = TextEditingController();
  final _amountFocus = FocusNode();
  final _noteFocus = FocusNode();

  DateTime selectedDate = DateTime.now();
  String? selectedCategory;
  bool isBusy = false;
  bool isSuccess = false;
  bool _noteExpanded = false;
  int _digitTick = 0;

  late final AnimationController _shakeCtrl;

  List<Object?> _snapshot() => [
    scope,
    type,
    amountController.text,
    noteController.text,
    selectedDate.toIso8601String(),
    selectedCategory ?? '',
  ];
  late List<Object?> _initialSnapshot;
  bool _hasUnsavedChanges() => !listEquals(_snapshot(), _initialSnapshot);

  @override
  void initState() {
    super.initState();
    _shakeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    );
    if (widget.editingEntry != null) {
      scope = widget.editingEntry!['scope'];
      type = widget.editingEntry!['type'];
      amountController.text = _IndianAmountFormatter.formatRaw(
        amountInputText(widget.editingEntry!['amount']),
      );
      noteController.text = widget.editingEntry!['note'] ?? '';
      _noteExpanded = noteController.text.isNotEmpty;
      selectedDate = DateTime.parse(widget.editingEntry!['date']);
      selectedCategory = widget.editingEntry!['category'];
    } else {
      final globalScope = ref.read(workspaceProvider);
      scope = globalScope == WorkspaceScope.business ? 'business' : 'personal';
      type = 'expense';
    }
    _initialSnapshot = _snapshot();
  }

  @override
  void dispose() {
    _shakeCtrl.dispose();
    amountController.dispose();
    noteController.dispose();
    _amountFocus.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  void _triggerShake() {
    if (AppMotion.reduced(context)) return;
    _shakeCtrl.forward(from: 0);
  }

  Future<void> _selectDate() async {
    AppHaptics.tap(context);
    final picked = await showDatePicker(
      context: context,
      initialDate: selectedDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() => selectedDate = picked);
    }
  }

  double? _parsedAmount() =>
      double.tryParse(amountController.text.replaceAll(',', '').trim());

  Future<void> _save({bool keepOpen = false}) async {
    final valid = _formKey.currentState?.validate() ?? false;
    if (!valid) {
      _triggerShake();
      final amt = _parsedAmount();
      if (amt == null || amt <= 0) {
        _amountFocus.requestFocus();
      }
      return;
    }

    final amount = _parsedAmount()!;
    setState(() => isBusy = true);
    try {
      final dio = ref.read(apiClientProvider);
      final payload = {
        'date': selectedDate.toIso8601String().split('T').first,
        'amount': amount,
        'type': type,
        'scope': scope,
        'category': selectedCategory,
        'note': noteController.text,
      };

      if (widget.editingEntry != null) {
        await dio.put('/entries/${widget.editingEntry!['id']}', data: payload);
      } else {
        await dio.post('/entries', data: payload);
      }

      if (!mounted) return;
      AppHaptics.success(context);
      setState(() {
        isBusy = false;
        isSuccess = true;
      });
      if (!AppMotion.reduced(context)) {
        await Future.delayed(const Duration(milliseconds: 220));
      }
      if (!mounted) return;

      bumpDataRefresh(ref);
      showSuccessSnackbar(
        context,
        widget.editingEntry != null ? 'Entry updated' : 'Entry added',
      );

      if (keepOpen) {
        setState(() {
          isSuccess = false;
          amountController.clear();
          noteController.clear();
          _noteExpanded = false;
          _initialSnapshot = _snapshot();
        });
        _amountFocus.requestFocus();
      } else {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          isBusy = false;
          isSuccess = false;
        });
        showApiErrorSnackbar(context, e, fallback: 'Failed to save entry');
      }
    }
  }

  void _openAllCategoriesModal(List<dynamic> filtered, Color scopeColor) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.6,
        ),
        padding: const EdgeInsets.all(24),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'All Categories',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            Flexible(
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: filtered.map((c) {
                    final name = c['name'].toString();
                    final isSelected = selectedCategory == name;
                    return ChoiceChip(
                      label: Text(name),
                      selected: isSelected,
                      selectedColor: scopeColor,
                      labelStyle: TextStyle(
                        color: isSelected
                            ? Colors.white
                            : const Color(0xFF18181B),
                        fontWeight: FontWeight.w600,
                      ),
                      onSelected: (_) {
                        AppHaptics.tap(ctx);
                        setState(() => selectedCategory = name);
                        Navigator.pop(ctx);
                      },
                    );
                  }).toList(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final categoriesAsync = ref.watch(categoriesProvider);
    final entriesAsync = ref.watch(entriesProvider(currentFYStart()));
    final typeAccentColor = type == 'income'
        ? const Color(0xFF059669)
        : const Color(0xFFDC2626);
    final scopeColor = scope == 'personal'
        ? const Color(0xFF0F52BA)
        : const Color(0xFFF59E0B);
    final isFreeUser = !hasPremiumAccess(ref.watch(authProvider).dbUser);
    final reduced = AppMotion.reduced(context);

    // Recent categories order from loaded entries
    final recentOrder = <String, int>{};
    final loadedEntries = entriesAsync.valueOrNull ?? const <dynamic>[];
    for (final raw in loadedEntries) {
      final cat = (raw as Map)['category']?.toString();
      if (cat != null && !recentOrder.containsKey(cat)) {
        recentOrder[cat] = recentOrder.length;
      }
    }

    final today = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
    );
    final yesterday = today.subtract(const Duration(days: 1));
    final selDay = DateTime(
      selectedDate.year,
      selectedDate.month,
      selectedDate.day,
    );

    return LuxuryBottomSheet(
      hasUnsavedChanges: _hasUnsavedChanges,
      accentEdgeColor: scopeColor,
      child: AnimatedBuilder(
        animation: _shakeCtrl,
        builder: (context, child) {
          final dx = reduced
              ? 0.0
              : math.sin(_shakeCtrl.value * math.pi * 4) *
                    6.0 *
                    (1 - _shakeCtrl.value);
          return Transform.translate(offset: Offset(dx, 0), child: child);
        },
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LuxurySheetHeader(
                title: widget.editingEntry != null ? 'Edit Entry' : 'New Entry',
                subtitle: widget.editingEntry != null
                    ? 'Update this transaction.'
                    : 'Log a new transaction.',
              ),
              const SizedBox(height: 18),

              // 1. Amount First (autofocus, ~40px JetBrains Mono, ₹ prefix, Indian grouping)
              const Text(
                'Amount',
                style: TextStyle(
                  fontSize: 12,
                  color: Color(0xFF64646A),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Semantics(
                label: 'Amount in rupees',
                // No per-keystroke animation here: re-keying this subtree on every
                // digit remounted the TextFormField and dropped fast typing.
                child: Builder(
                  builder: (context) => TextFormField(
                    controller: amountController,
                    focusNode: _amountFocus,
                    autofocus: widget.editingEntry == null,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    textInputAction: TextInputAction.next,
                    inputFormatters: [_IndianAmountFormatter()],
                    validator: (_) {
                      final amt = _parsedAmount();
                      if (amt == null || amt <= 0) {
                        return 'Enter an amount above zero';
                      }
                      return null;
                    },
                    onChanged: (_) => setState(() => _digitTick++),
                    style: TextStyle(
                      fontFamily: AppFonts.mono,
                      fontSize: 38,
                      height: 1.15,
                      fontWeight: FontWeight.bold,
                      color: typeAccentColor,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                    decoration: InputDecoration(
                      prefixText: '₹ ',
                      prefixStyle: TextStyle(
                        fontFamily: AppFonts.mono,
                        fontSize: 36,
                        fontWeight: FontWeight.bold,
                        color: typeAccentColor,
                      ),
                      hintText: '0',
                      errorMaxLines: 2,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: Color(0xFFE2E2E5)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: Color(0xFFE2E2E5)),
                      ),
                      // Neutral ink focus ring: a red ring on an empty field read as an error.
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(
                          color: Color(0xFF18181B),
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // 2. Scope & Type sliding segmented toggles
              LuxurySegmentedToggle<String>(
                value: scope,
                items: [
                  LuxurySegmentItem(
                    value: 'personal',
                    label: 'Personal',
                    selectedColor: const Color(0xFF0F52BA),
                  ),
                  LuxurySegmentItem(
                    value: 'business',
                    label: 'Business',
                    selectedColor: const Color(0xFFB45309),
                  ),
                ],
                onChanged: (val) => setState(() => scope = val),
              ),
              const SizedBox(height: 12),

              LuxurySegmentedToggle<String>(
                value: type,
                items: [
                  LuxurySegmentItem(
                    value: 'expense',
                    label: 'Expense',
                    selectedColor: const Color(0xFFDC2626),
                  ),
                  LuxurySegmentItem(
                    value: 'income',
                    label: 'Income',
                    selectedColor: const Color(0xFF059669),
                  ),
                ],
                onChanged: (val) => setState(() {
                  if (val != type) selectedCategory = null;
                  type = val;
                }),
              ),
              const SizedBox(height: 18),

              // 3. Category Pills (recent first, horizontal scroll + "+ More")
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Category',
                    style: TextStyle(
                      fontSize: 12,
                      color: Color(0xFF64646A),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (isFreeUser)
                    const Text(
                      'Preset only',
                      style: TextStyle(fontSize: 11, color: Color(0xFF64646A)),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              FormField<String>(
                validator: (_) =>
                    selectedCategory == null ? 'Choose a category' : null,
                builder: (fieldState) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      categoriesAsync.when(
                        data: (cats) {
                          final filtered =
                              cats
                                  .where(
                                    (c) =>
                                        c['type'] == type &&
                                        (!isFreeUser || c['is_preset'] == true),
                                  )
                                  .toList()
                                ..sort((a, b) {
                                  final ra = recentOrder[a['name']] ?? 9999;
                                  final rb = recentOrder[b['name']] ?? 9999;
                                  if (ra != rb) return ra.compareTo(rb);
                                  return (a['name'] as String).compareTo(
                                    b['name'] as String,
                                  );
                                });

                          if (selectedCategory != null &&
                              !filtered.any(
                                (c) => c['name'] == selectedCategory,
                              )) {
                            filtered.insert(0, {
                              'name': selectedCategory,
                              'type': type,
                            });
                          }

                          final displayCats = filtered.length <= 8
                              ? filtered
                              : filtered.take(8).toList();

                          return SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                ...List.generate(displayCats.length, (i) {
                                  final name = displayCats[i]['name']
                                      .toString();
                                  final isSelected = selectedCategory == name;
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: AnimatedScale(
                                      scale: isSelected ? 1.04 : 1.0,
                                      duration: reduced
                                          ? Duration.zero
                                          : AppMotion.fast,
                                      curve: reduced
                                          ? Curves.linear
                                          : AppMotion.pop,
                                      child: Semantics(
                                        button: true,
                                        selected: isSelected,
                                        child: InkWell(
                                          onTap: () {
                                            AppHaptics.tap(context);
                                            setState(
                                              () => selectedCategory = name,
                                            );
                                            fieldState.didChange(name);
                                          },
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                          child: Container(
                                            constraints: const BoxConstraints(
                                              minHeight: 44,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 16,
                                              vertical: 10,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isSelected
                                                  ? scopeColor
                                                  : Colors.white,
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              border: Border.all(
                                                color: isSelected
                                                    ? scopeColor
                                                    : fieldState.hasError
                                                    ? Theme.of(
                                                        context,
                                                      ).colorScheme.error
                                                    : const Color(0xFFE2E2E5),
                                              ),
                                            ),
                                            alignment: Alignment.center,
                                            child: Text(
                                              name,
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                                color: isSelected
                                                    ? Colors.white
                                                    : const Color(0xFF18181B),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                                if (filtered.length > 8)
                                  InkWell(
                                    onTap: () {
                                      AppHaptics.tap(context);
                                      _openAllCategoriesModal(
                                        filtered,
                                        scopeColor,
                                      );
                                    },
                                    borderRadius: BorderRadius.circular(999),
                                    child: Container(
                                      constraints: const BoxConstraints(
                                        minHeight: 44,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 10,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF4F4F5),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                        border: Border.all(
                                          color: const Color(0xFFE2E2E5),
                                        ),
                                      ),
                                      alignment: Alignment.center,
                                      child: const Text(
                                        '+ More',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF64646A),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                        loading: () => const Padding(
                          padding: EdgeInsets.all(12),
                          child: Text('Loading categories...'),
                        ),
                        error: (_, _) => const Padding(
                          padding: EdgeInsets.all(12),
                          child: Text('Error loading categories'),
                        ),
                      ),
                      if (fieldState.hasError)
                        Padding(
                          padding: const EdgeInsets.only(left: 12, top: 6),
                          child: Text(
                            fieldState.errorText!,
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 16),

              // 4. Date Quick Chips
              const Text(
                'Date',
                style: TextStyle(
                  fontSize: 12,
                  color: Color(0xFF64646A),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _DateChip(
                    label: 'Today',
                    selected: selDay == today,
                    onTap: () {
                      AppHaptics.tap(context);
                      setState(() => selectedDate = DateTime.now());
                    },
                  ),
                  _DateChip(
                    label: 'Yesterday',
                    selected: selDay == yesterday,
                    onTap: () {
                      AppHaptics.tap(context);
                      setState(
                        () => selectedDate = DateTime.now().subtract(
                          const Duration(days: 1),
                        ),
                      );
                    },
                  ),
                  _DateChip(
                    label: (selDay != today && selDay != yesterday)
                        ? DateFormat('dd MMM yyyy').format(selectedDate)
                        : 'Pick…',
                    selected: selDay != today && selDay != yesterday,
                    icon: Icons.calendar_today,
                    onTap: _selectDate,
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // 5. Collapsed Note behind "Add note"
              if (!_noteExpanded)
                TextButton.icon(
                  onPressed: () {
                    AppHaptics.tap(context);
                    setState(() => _noteExpanded = true);
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => _noteFocus.requestFocus(),
                    );
                  },
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add note'),
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF64646A),
                    minimumSize: const Size(48, 44),
                  ),
                )
              else ...[
                const Text(
                  'Note (Optional)',
                  style: TextStyle(
                    fontSize: 12,
                    color: Color(0xFF64646A),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: noteController,
                  focusNode: _noteFocus,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) {
                    if (!isBusy) _save();
                  },
                  decoration: InputDecoration(
                    hintText: 'Add a note...',
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFFE2E2E5)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFFE2E2E5)),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 24),

              // 6. Actions
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.maybePop(context),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        side: const BorderSide(color: Color(0xFFE2E2E5)),
                      ),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(
                          color: Color(0xFF18181B),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: LuxuryPrimaryButton(
                      onPressed: () => _save(),
                      isBusy: isBusy,
                      isSuccess: isSuccess,
                      text: widget.editingEntry != null
                          ? 'Update Entry'
                          : 'Add Entry',
                    ),
                  ),
                ],
              ),
              if (widget.editingEntry == null) ...[
                const SizedBox(height: 8),
                Center(
                  child: TextButton(
                    onPressed: isBusy ? null : () => _save(keepOpen: true),
                    child: const Text('Save and add another'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DateChip extends StatelessWidget {
  final String label;
  final bool selected;
  final IconData? icon;
  final VoidCallback onTap;

  const _DateChip({
    required this.label,
    required this.selected,
    this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF121316) : Colors.white,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? const Color(0xFF121316) : const Color(0xFFE2E2E5),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 14,
                color: selected ? Colors.white : const Color(0xFF64646A),
              ),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.white : const Color(0xFF18181B),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
