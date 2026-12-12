import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/widgets/app_text_field.dart';

class CountryDialCode {
  const CountryDialCode({required this.code, required this.label});

  final String code;
  final String label;
}

/// Phone input composed of a country code dropdown (defaulting to `+91`) and
/// a local phone number field, synchronized with a single [controller].
///
/// When the local number is blank, [controller.text] is kept empty so optional
/// phone fields remain blank rather than storing a bare dial code.
class AppPhoneField extends StatefulWidget {
  const AppPhoneField({
    super.key,
    required this.controller,
    required this.label,
    this.hintText = '98765 43210',
    this.helperText,
    this.errorText,
    this.enabled = true,
    this.onChanged,
    this.textInputAction,
    this.onSubmitted,
    this.defaultCountryCode = '+91',
  });

  final TextEditingController controller;
  final String label;
  final String hintText;
  final String? helperText;
  final String? errorText;
  final bool enabled;
  final ValueChanged<String>? onChanged;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final String defaultCountryCode;

  static const List<CountryDialCode> commonCodes = [
    CountryDialCode(code: '+91', label: 'IN +91'),
    CountryDialCode(code: '+1', label: 'US/CA +1'),
    CountryDialCode(code: '+44', label: 'UK +44'),
    CountryDialCode(code: '+971', label: 'AE +971'),
    CountryDialCode(code: '+65', label: 'SG +65'),
    CountryDialCode(code: '+61', label: 'AU +61'),
    CountryDialCode(code: '+966', label: 'SA +966'),
    CountryDialCode(code: '+974', label: 'QA +974'),
    CountryDialCode(code: '+49', label: 'DE +49'),
    CountryDialCode(code: '+33', label: 'FR +33'),
    CountryDialCode(code: '+81', label: 'JP +81'),
    CountryDialCode(code: '+86', label: 'CN +86'),
  ];

  @override
  State<AppPhoneField> createState() => _AppPhoneFieldState();
}

class _AppPhoneFieldState extends State<AppPhoneField> {
  late String _countryCode;
  late final TextEditingController _localController;
  bool _syncingFromLocal = false;

  @override
  void initState() {
    super.initState();
    _countryCode = widget.defaultCountryCode;
    _localController = TextEditingController();
    _syncFromExternal();
    widget.controller.addListener(_onExternalChanged);
    _localController.addListener(_onLocalChanged);
  }

  @override
  void didUpdateWidget(covariant AppPhoneField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onExternalChanged);
      widget.controller.addListener(_onExternalChanged);
      _syncFromExternal();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onExternalChanged);
    _localController.removeListener(_onLocalChanged);
    _localController.dispose();
    super.dispose();
  }

  void _onExternalChanged() {
    if (_syncingFromLocal) return;
    _syncFromExternal();
  }

  void _syncFromExternal() {
    final raw = widget.controller.text.trim();
    if (raw.isEmpty) {
      if (_localController.text.isNotEmpty) {
        _localController.text = '';
      }
      return;
    }

    var nextCode = widget.defaultCountryCode;
    var nextLocal = raw;

    if (raw.startsWith('+')) {
      final matched = _matchDialCode(raw);
      if (matched != null) {
        nextCode = matched;
        nextLocal = raw.substring(matched.length).trimLeft();
      } else {
        final fallback = RegExp(r'^(\+\d{1,4})\s*(.*)$').firstMatch(raw);
        if (fallback != null) {
          nextCode = fallback.group(1)!;
          nextLocal = fallback.group(2)!.trimLeft();
        }
      }
    }

    if (mounted) {
      setState(() => _countryCode = nextCode);
    } else {
      _countryCode = nextCode;
    }
    if (_localController.text != nextLocal) {
      _localController.value = TextEditingValue(
        text: nextLocal,
        selection: TextSelection.collapsed(offset: nextLocal.length),
      );
    }
  }

  String? _matchDialCode(String raw) {
    final sorted = [...AppPhoneField.commonCodes]
      ..sort((a, b) => b.code.length.compareTo(a.code.length));
    for (final entry in sorted) {
      if (raw.startsWith(entry.code)) {
        return entry.code;
      }
    }
    return null;
  }

  void _onLocalChanged() {
    _pushToExternal();
  }

  void _pushToExternal() {
    final local = _localController.text.trim();
    final combined = local.isEmpty
        ? ''
        : (local.startsWith('+') ? local : '$_countryCode $local');
    if (widget.controller.text == combined) return;
    _syncingFromLocal = true;
    widget.controller.value = TextEditingValue(
      text: combined,
      selection: TextSelection.collapsed(offset: combined.length),
    );
    _syncingFromLocal = false;
    widget.onChanged?.call(combined);
  }

  List<CountryDialCode> get _dropdownItems {
    if (AppPhoneField.commonCodes.any((c) => c.code == _countryCode)) {
      return AppPhoneField.commonCodes;
    }
    return [
      CountryDialCode(code: _countryCode, label: _countryCode),
      ...AppPhoneField.commonCodes,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final items = _dropdownItems;
    final codeLabelStyle = AppTypography.labelLarge.copyWith(
      fontWeight: FontWeight.w500,
      color: AppColors.onSurface,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 108,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(child: Text('Code', style: codeLabelStyle)),
              const SizedBox(height: AppSpacing.xs),
              Semantics(
                label: 'Country code',
                child: DropdownButtonFormField<String>(
                  initialValue: _countryCode,
                  isExpanded: true,
                  decoration: const InputDecoration(),
                  selectedItemBuilder: (context) => [
                    for (final item in items)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(item.code, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  items: [
                    for (final item in items)
                      DropdownMenuItem(
                        value: item.code,
                        child: Text(item.label),
                      ),
                  ],
                  onChanged: widget.enabled
                      ? (code) {
                          if (code == null || code == _countryCode) return;
                          setState(() => _countryCode = code);
                          _pushToExternal();
                        }
                      : null,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: AppTextField(
            controller: _localController,
            label: widget.label,
            hintText: widget.hintText,
            helperText: widget.helperText,
            errorText: widget.errorText,
            enabled: widget.enabled,
            keyboardType: TextInputType.phone,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[\d\s\-()+]')),
            ],
            textInputAction: widget.textInputAction,
            onSubmitted: widget.onSubmitted,
          ),
        ),
      ],
    );
  }
}
