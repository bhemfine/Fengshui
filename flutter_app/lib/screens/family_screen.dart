import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'package:inkstone/data/household.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/theme/colors.dart';
import 'package:inkstone/theme/typography.dart';
import 'package:inkstone/widgets/person_sheet.dart';
import 'package:inkstone/widgets/widgets.dart';

/// Me > Family: you, your partner and anyone else who lives with you.
/// Everyone here can be ticked in Read my home.
class FamilyScreen extends StatelessWidget {
  const FamilyScreen({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<KuaPerson>>(
    valueListenable: household,
    builder: (context, people, _) => InkstoneScaffold(
      title: 'Family',
      showBack: true,
      fallbackRoute: Routes.profile,
      children: [
        Text(
          'The people here are used for Kua directions, compatibility and home readings. Birth details stay on this phone.',
          style: InkText.small,
        ),
        for (final (i, p) in people.indexed)
          _PersonRow(
            key: Key('fam-$i'),
            person: p,
            role: i == 0 ? 'You' : (i == 1 ? 'Partner' : relationLabel(p.relation)),
            onEdit: () async {
              if (i == 0) {
                await context.push(Routes.birth);
                return;
              }
              final edited = await showPersonSheet(
                context,
                initial: p,
                title: i == 1 ? 'Edit partner' : 'Edit ${shortName(p)}',
                fixedRelation: i == 1 ? 'partner' : null,
              );
              if (edited == null) return;
              if (i == 1) {
                await setPartner(edited);
              } else {
                await updateFamilyMember(i, edited);
              }
            },
            onRemove: i < 2
                ? null
                : () async {
                    final gone = await removeFamilyMember(i);
                    if (gone == null || !context.mounted) return;
                    showUndoSnack(context, '${shortName(gone)} removed.', () => insertFamilyMember(i, gone));
                  },
          ),
        const SizedBox(height: 12),
        GhostButton(
          key: const Key('fam-add'),
          label: 'Add someone who lives with you',
          icon: Icons.person_add_alt,
          onPressed: () async {
            final p = await showPersonSheet(context);
            if (p != null) await addFamilyMember(p);
          },
        ),
      ],
    ),
  );
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({super.key, required this.person, required this.role, required this.onEdit, this.onRemove});
  final KuaPerson person;
  final String role;
  final VoidCallback onEdit;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Material(
      color: AppColors.cardFill,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: AppColors.goldDim)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onEdit,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(person.name, style: InkText.body(weight: FontWeight.w600)),
                        if (person.example) const ExampleBadge(),
                      ],
                    ),
                    Text(
                      '$role · ${birthLabel(person)} · Kua ${person.kua.kua}${person.timeKnown ? '' : ' · time unknown'}',
                      style: InkText.small,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Edit ${shortName(person)}',
                icon: const Icon(Icons.edit_outlined, color: AppColors.gold),
                onPressed: onEdit,
              ),
              if (onRemove != null)
                IconButton(
                  tooltip: 'Remove ${shortName(person)}',
                  icon: const Icon(Icons.delete_outline, color: AppColors.care),
                  onPressed: onRemove,
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
