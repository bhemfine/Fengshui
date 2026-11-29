import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:inkstone/data/current_home.dart';
import 'package:inkstone/data/home_plan_store.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/theme/colors.dart';
import 'package:inkstone/theme/typography.dart';
import 'package:inkstone/widgets/house_save.dart';
import 'package:inkstone/widgets/widgets.dart';
import 'package:inkstone_engine/inkstone_engine.dart';

class FloorUploadScreen extends StatefulWidget {
  const FloorUploadScreen({super.key});
  @override
  State<FloorUploadScreen> createState() => _FloorUploadScreenState();
}

class _FloorUploadScreenState extends State<FloorUploadScreen> {
  late int _deg = currentHome.value.facingDegrees.round();
  late double _rot = currentHome.value.planRotationDeg;
  SavedPlan? _saved;

  @override
  void initState() {
    super.initState();
    currentHome.addListener(_onHome);
    _refreshPlan();
  }

  void _onHome() {
    if (!mounted) return;
    // The home can be replaced from elsewhere (quick check, Delete my data),
    // so the plan photo shown here is re-read too.
    unawaited(_refreshPlan());
    setState(() {
      _deg = currentHome.value.facingDegrees.round();
      _rot = currentHome.value.planRotationDeg;
    });
  }

  Future<void> _refreshPlan() async {
    final p = await HomePlanStore.load();
    if (mounted) setState(() => _saved = p);
  }

  String get _dir {
    final d = nearestPalace(_deg.toDouble());
    return directionLong[d]!;
  }

  @override
  void dispose() {
    currentHome.removeListener(_onHome);
    super.dispose();
  }

  Future<void> _persist({int? deg, double? rot, bool? example}) async {
    final h = currentHome.value;
    await setCurrentHome(
      h.copyWith(
        facingDegrees: (deg ?? _deg).toDouble(),
        planRotationDeg: rot ?? _rot,
        example: example ?? h.example,
      ),
    );
  }

  void _nudgeDeg(int delta) {
    final next = (_deg + delta) % 360;
    setState(() => _deg = next);
    unawaited(_persist(deg: next));
  }

  void _setRot(double v) {
    setState(() => _rot = v);
    unawaited(_persist(rot: v));
  }

  Future<void> _pick(ImageSource source) async {
    try {
      final x = await ImagePicker().pickImage(source: source, maxWidth: 2400);
      if (x == null) return;
      final bytes = await x.readAsBytes();
      final ext = x.name.contains('.') ? x.name.split('.').last : 'jpg';
      final src = source == ImageSource.camera ? 'camera' : 'upload';
      final p = await HomePlanStore.save(
        bytes,
        ext: ext,
        source: src,
        confirmed: true,
      );
      if (!mounted) return;
      setState(() => _saved = p);
      // A photo alone does not make the example home "yours": its facing,
      // year and address are still the example's until a quick check replaces them.
      await _persist();
    } catch (_) {
      if (mounted) {
        showInkSnack(
          context,
          source == ImageSource.camera
              ? 'Could not open the camera. You can still choose a photo from the gallery.'
              : 'Could not open the photo picker.',
        );
      }
    }
  }

  // No pretend "reading" pause: the result is worked out instantly on the phone.
  void _read() {
    unawaited(_persist());
    context.push(Routes.floorResult);
  }

  @override
  Widget build(BuildContext context) {
    final home = currentHome.value;
    return InkstoneScaffold(
      title: 'Add your floor plan',
      showBack: true,
      fallbackRoute: Routes.floorResult,
      actions: [savedHomesAction(context)],
      stickyCta: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          MidnightButton(
            label: 'Read my home',
            onPressed: _read,
          ),
        ],
      ),
      children: [
        InkstoneCard(
          key: const Key('fu-quick-check'),
          title: 'Buying or checking a home?',
          margin: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Facing and Kua for one or two people, plus the HDB, condo and landed checklist. Works offline. Or paste a PropertyGuru, 99.co or HDB Flat Portal link to fill in the address.',
                style: InkText.small,
              ),
              const SizedBox(height: 10),
              GhostButton(
                key: const Key('fu-import'),
                label: 'Paste a listing link',
                icon: Icons.link,
                onPressed: () async {
                  await context.push(Routes.listingImport);
                  _refreshPlan();
                },
              ),
              const SizedBox(height: 8),
              ButtonRow(
                first: MidnightButton(
                  label: 'Quick check',
                  onPressed: () => context.push(Routes.quickCheck),
                ),
                second: GhostButton(
                  label: 'Checklist',
                  onPressed: () => context.push(Routes.homeChecklist),
                ),
              ),
              const SizedBox(height: 8),
              GhostButton(
                key: const Key('fu-saved-homes'),
                label: 'Saved homes',
                icon: Icons.bookmarks_outlined,
                onPressed: () => context.push(Routes.savedHomes),
              ),
            ],
          ),
        ),
        if (_saved != null)
          FloorPlanOverlay(
            home: home.copyWith(
              facingDegrees: _deg.toDouble(),
              planRotationDeg: _rot,
            ),
            image: File(_saved!.file.path),
            height: 280,
          )
        else
          Container(
            height: 200,
            decoration: BoxDecoration(
              color: const Color(0xE60B1026),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.goldDim),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.space_dashboard_outlined,
                  size: 44,
                  color: AppColors.gold,
                ),
                const SizedBox(height: 10),
                Text(
                  'No plan chosen yet',
                  style: InkText.body(color: AppColors.ivory2),
                ),
                const SizedBox(height: 4),
                Text(
                  'Take a photo or pick one from the gallery.',
                  style: InkText.small,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        ButtonRow(
          first: GhostButton(
            label: 'Choose from gallery',
            onPressed: () => _pick(ImageSource.gallery),
          ),
          second: GhostButton(
            label: 'Photograph a plan',
            onPressed: () => _pick(ImageSource.camera),
          ),
        ),
        const SizedBox(height: 8),
        GhostButton(
          label: 'Use the example home (Tampines, 142°)',
          onPressed: () async {
                  await clearCurrentHome();
                  if (!mounted) return;
                  setState(() {});
                  showInkSnack(
                    context,
                    'Example home loaded. Your saved plan, if any, is unchanged.',
                  );
                },
        ),
        InkstoneCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Front door faces',
                style: InkText.body(size: 15, color: AppColors.ivory2),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  InkIconButton(
                    icon: Icons.remove,
                    semanticLabel: 'Decrease bearing',
                    onTap: () => _nudgeDeg(-1),
                  ),
                  Expanded(
                    child: Text(
                      '$_deg° $_dir',
                      textAlign: TextAlign.center,
                      style: InkText.body(size: 17),
                    ),
                  ),
                  InkIconButton(
                    icon: Icons.add,
                    semanticLabel: 'Increase bearing',
                    onTap: () => _nudgeDeg(1),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Rotate the plan so the front door is at the bottom',
                style: InkText.body(size: 15, color: AppColors.ivory2),
              ),
              Row(
                children: [
                  InkIconButton(
                    icon: Icons.rotate_left,
                    semanticLabel: 'Turn the plan a quarter left',
                    onTap: () => _setRot((_rot - 90) % 360),
                  ),
                  Expanded(
                    child: Slider(
                      value: _rot,
                      min: 0,
                      max: 359,
                      divisions: 359,
                      label: '${_rot.round()}°',
                      semanticFormatterCallback: (v) => '${v.round()} degrees',
                      onChanged: _setRot,
                    ),
                  ),
                  InkIconButton(
                    icon: Icons.rotate_right,
                    semanticLabel: 'Turn the plan a quarter right',
                    onTap: () => _setRot((_rot + 90) % 360),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        for (final (i, s) in const [
          'Lay the plan flat, in good light.',
          'Show all rooms, including the door.',
          'Stand at the door facing out to take the bearing.',
          'Rotate the photo so the front of the home sits at the bottom of the grid.',
        ].indexed)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 11),
            decoration: BoxDecoration(
              border: i == 0
                  ? null
                  : const Border(top: BorderSide(color: AppColors.hairline)),
            ),
            child: Text(s, style: InkText.small),
          ),
      ],
    );
  }
}
