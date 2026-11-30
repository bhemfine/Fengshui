import 'package:flutter/material.dart';
import 'package:inkstone_engine/inkstone_engine.dart';

import '../data/household.dart';
import '../theme/colors.dart';
import '../theme/typography.dart';
import 'choice_pills.dart';
import 'gold_button.dart';

/// Opens the add/edit sheet. Returns the person, or null if cancelled.
Future<KuaPerson?> showPersonSheet(
  BuildContext context, {
  KuaPerson? initial,
  String title = 'Add a person',
  bool askRelation = true,
  String? fixedRelation,
}) =>
    showModalBottomSheet<KuaPerson>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.ink2,
      builder: (_) => PersonSheet(initial: initial, title: title, askRelation: askRelation, fixedRelation: fixedRelation),
    );

/// Name, birth date, optional birth time, gender and relation. Only the date
/// and gender are needed (for Kua); the time adds the hour pillar.
class PersonSheet extends StatefulWidget {
  const PersonSheet({super.key, this.initial, required this.title, this.askRelation = true, this.fixedRelation});
  final KuaPerson? initial;
  final String title;
  final bool askRelation;
  final String? fixedRelation;

  @override
  State<PersonSheet> createState() => _PersonSheetState();
}

class _PersonSheetState extends State<PersonSheet> {
  late final _name = TextEditingController(text: widget.initial?.name ?? '');
  late DateTime? _date = widget.initial?.birth;
  late TimeOfDay? _time = widget.initial == null || !widget.initial!.timeKnown
      ? null
      : TimeOfDay(hour: widget.initial!.birth.hour, minute: widget.initial!.birth.minute);
  late Gender? _gender = widget.initial?.gender;
  late String? _relation = widget.fixedRelation ?? widget.initial?.relation;
  bool _tried = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    if (_date == null || _gender == null || _name.text.trim().isEmpty) {
      setState(() => _tried = true);
      return;
    }
    final d = _date!;
    Navigator.of(context).pop(
      KuaPerson(
        name: _name.text.trim(),
        birth: DateTime(d.year, d.month, d.day, _time?.hour ?? 12, _time?.minute ?? 0),
        gender: _gender!,
        timeKnown: _time != null,
        saved: true,
        relation: _relation,
      ),
    );
  }

  String? _err(bool missing, String text) => _tried && missing ? text : null;

  @override
  Widget build(BuildContext context) {
    final d = _date;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title, style: InkText.h2),
            Text('Kept on this phone only.', style: InkText.small),
            const SizedBox(height: 14),
            TextField(
              key: const Key('ps-name'),
              controller: _name,
              textCapitalization: TextCapitalization.words,
              style: InkText.body(size: 15),
              decoration: InputDecoration(labelText: 'Name', errorText: _err(_name.text.trim().isEmpty, 'Add a name or nickname.')),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            ButtonRow(
              first: GhostButton(
                key: const Key('ps-date'),
                label: d == null ? 'Birth date' : '${d.day}/${d.month}/${d.year}',
                icon: Icons.calendar_today_outlined,
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: d ?? DateTime(1990, 1, 1),
                    firstDate: DateTime(1900),
                    lastDate: DateTime.now(),
                  );
                  if (picked != null) setState(() => _date = picked);
                },
              ),
              second: GhostButton(
                key: const Key('ps-time'),
                label: _time == null ? 'Time (optional)' : _time!.format(context),
                icon: Icons.schedule,
                onPressed: () async {
                  final t = await showTimePicker(context: context, initialTime: _time ?? const TimeOfDay(hour: 12, minute: 0));
                  if (t != null) setState(() => _time = t);
                },
              ),
            ),
            if (_err(d == null, 'Pick the birth date.') case final e?)
              Padding(padding: const EdgeInsets.only(top: 4), child: Text(e, style: InkText.body(size: 14, color: AppColors.care))),
            if (_time != null)
              Align(
                alignment: Alignment.centerLeft,
                child: LinkButton(label: 'Birth time not known', center: false, onPressed: () => setState(() => _time = null)),
              ),
            FieldBlock(
              label: 'Gender (for the Kua number)',
              child: ChoicePills<Gender>(
                options: const [(Gender.female, 'Female'), (Gender.male, 'Male')],
                selected: _gender,
                onSelected: (g) => setState(() => _gender = g),
              ),
            ),
            if (_err(_gender == null, 'Choose one; Kua differs for men and women.') case final e?)
              Padding(padding: const EdgeInsets.only(top: 4), child: Text(e, style: InkText.body(size: 14, color: AppColors.care))),
            if (widget.askRelation && widget.fixedRelation == null)
              FieldBlock(
                label: 'Who is this?',
                child: ChoicePills<String>(
                  options: [for (final r in familyRelations.where((r) => r != 'partner')) (r, relationLabel(r))],
                  selected: _relation,
                  onSelected: (r) => setState(() => _relation = r),
                ),
              ),
            const SizedBox(height: 16),
            MidnightButton(key: const Key('ps-save'), label: 'Save', onPressed: _save),
          ],
        ),
      ),
    );
  }
}
