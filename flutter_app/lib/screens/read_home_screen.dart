import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:inkstone_engine/inkstone_engine.dart';

import 'package:inkstone/data/current_home.dart';
import 'package:inkstone/data/home_plan_store.dart';
import 'package:inkstone/data/house_records.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/quick_check.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/screens/home_reading_screen.dart';
import 'package:inkstone/screens/listing_import_screen.dart';
import 'package:inkstone/screens/map_bearing_screen.dart' show MapBearingArgs;
import 'package:inkstone/screens/quick_check_screen.dart' show QuickEntrySheet;
import 'package:inkstone/theme/colors.dart';
import 'package:inkstone/theme/typography.dart';
import 'package:inkstone/widgets/widgets.dart';

/// Route extra for [ReadHomeScreen].
class ReadHomeArgs {
  const ReadHomeArgs({this.prefill, this.draftId, this.draftName, this.sameHome = false, this.replacesId});

  /// From a listing, or a saved draft to continue.
  final QuickCheckPrefill? prefill;

  /// The saved draft this run keeps writing to.
  final String? draftId;
  final String? draftName;

  /// Reading the current home again (for example to add a person): its saved
  /// plan photo is kept. Otherwise a plan left from another home is not used.
  final bool sameHome;

  /// A saved reading this run will replace when it finishes (it is kept until then).
  final String? replacesId;
}

/// "Read my home": one guided path in four short steps (PLAN.md section 23).
///
/// 1. Where is the home? (listing link or type + year)
/// 2. Who lives here? (ticks; buying, renting or living there)
/// 3. Which way does it face? (compass, map, eight directions or degrees)
/// 4. Floor plan (optional)
///
/// A draft is saved silently after every step, so nothing is lost if the app
/// is closed. Only what is needed for a reading is required: type, year, at
/// least one person and the facing.
class ReadHomeScreen extends StatefulWidget {
  const ReadHomeScreen({super.key, this.args = const ReadHomeArgs()});
  final ReadHomeArgs args;

  static const steps = ['Where is the home?', 'Who lives here?', 'Which way does it face?', 'Floor plan'];

  @override
  State<ReadHomeScreen> createState() => _ReadHomeScreenState();
}

class _ReadHomeScreenState extends State<ReadHomeScreen> {
  int _step = 0;
  bool _tried = false; // show what is missing only after Next was tapped

  // Step 1
  PropertyType? _type;
  final _year = TextEditingController();
  bool? _beforeLiChun;
  bool _yearApprox = false;
  HomeDetails? _listing;
  String? _facingHint;
  final _address = TextEditingController();
  final _floor = TextEditingController();
  bool _moreDetails = false;

  // Step 2
  final Set<int> _picked = {0, 1};
  final List<KuaPerson> _extra = [];
  Tenure? _tenure;

  // Step 3
  double? _door;
  double? _balcony;
  bool _alsoBalcony = false;
  final _deg = TextEditingController();
  String? _degError;

  // Step 4
  SavedPlan? _plan;
  double _rot = 0;
  bool _planChanged = false;

  String? _draftId;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _draftId = widget.args.draftId;
    final p = widget.args.prefill;
    // A draft, or a saved reading being changed, restores everything incl. the
    // facing; a listing only fills step 1.
    if (p != null) _apply(p, resume: widget.args.draftId != null || widget.args.replacesId != null);
  }

  @override
  void dispose() {
    _year.dispose();
    _address.dispose();
    _floor.dispose();
    _deg.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // -- state in and out -------------------------------------------------------

  void _apply(QuickCheckPrefill p, {bool resume = false}) {
    _type = p.type ?? _type;
    if (p.completionYear != null) _year.text = '${p.completionYear}';
    if (p.yearText != null && p.yearText!.isNotEmpty) _year.text = p.yearText!;
    _yearApprox = p.completionApprox;
    _beforeLiChun = p.beforeLiChun ?? _beforeLiChun;
    _facingHint = p.facingHint ?? _facingHint;
    final h = p.home;
    if (h != null && !h.isEmpty) {
      _listing = h;
      _address.text = h.address ?? '';
      _floor.text = h.floor ?? '';
    }
    // A listing never fills the facing; a draft of this wizard may have one.
    if (resume) {
      _door = p.facings[FacingMethod.mainDoor];
      _balcony = p.facings[FacingMethod.balcony];
      _alsoBalcony = p.method == FacingMethod.unsure;
      if (p.picked.isNotEmpty) {
        _picked
          ..clear()
          ..addAll(p.picked);
      }
      _extra
        ..clear()
        ..addAll(p.extraPeople);
      _tenure = p.tenure;
      _rot = p.planRotationDeg ?? 0;
      _step = (p.step ?? 0).clamp(0, 3);
      if (_step == 3 && widget.args.sameHome) _loadPlan();
    }
  }

  int? get _yearValue {
    final y = int.tryParse(_year.text.trim());
    if (y == null || y < 1900 || y > DateTime.now().year + 6) return null;
    return y;
  }

  bool get _periodAmbiguous {
    final y = _yearValue;
    return y != null && periodForCompletion(y).ambiguous;
  }

  HomeDetails? get _details {
    final address = _address.text.trim();
    final floor = _floor.text.trim();
    final base = _listing;
    final d = HomeDetails(
      address: address.isEmpty ? null : address,
      postalCode: base?.postalCode,
      floor: floor.isEmpty ? null : floor,
      unit: base?.unit,
      lat: base?.lat,
      lng: base?.lng,
      source: base?.source,
    );
    return d.isEmpty && d.source == null ? null : d;
  }

  List<KuaPerson> get _household => household.value;

  List<KuaPerson> get _people => [
    for (final (i, p) in _household.indexed)
      if (_picked.contains(i)) p,
    ..._extra,
  ];

  Map<FacingMethod, double> get _facings => {
    FacingMethod.mainDoor: ?_door,
    if (_alsoBalcony) FacingMethod.balcony: ?_balcony,
  };

  QuickCheckPrefill _prefill() => QuickCheckPrefill(
    type: _type,
    completionYear: _yearValue,
    completionApprox: _yearApprox,
    yearText: _year.text.trim(),
    beforeLiChun: _beforeLiChun,
    home: _details,
    facingHint: _facingHint,
    method: _alsoBalcony ? FacingMethod.unsure : FacingMethod.mainDoor,
    facings: _facings,
    picked: _picked.toList()..sort(),
    extraPeople: List.of(_extra),
    tenure: _tenure,
    step: _step,
    planRotationDeg: _rot,
  );

  /// Silent auto-save: no name dialog. Named from the address, or "Untitled home".
  Future<void> _autosave() async {
    // Nothing entered yet: do not leave an empty "Untitled home" behind.
    if (_draftId == null && _type == null && _year.text.trim().isEmpty && _listing == null && _address.text.trim().isEmpty) return;
    try {
      final draft = _prefill();
      final r = await saveHouseDraft(
        id: _draftId,
        name: suggestedDraftName(existingName: widget.args.draftName, draft: draft),
        draft: draft,
      );
      _draftId = r.id;
    } catch (_) {
      // Saving a draft must never stop the reading.
    }
  }

  // -- validation -----------------------------------------------------------

  String? get _typeError => _tried && _step == 0 && _type == null ? 'Choose the type of home.' : null;

  String? get _yearError {
    if (!_tried || _step != 0) return null;
    final t = _year.text.trim();
    if (t.isEmpty) return 'Type the year it was completed (TOP), for example 2012.';
    if (_yearValue == null) return 'Use a year such as 2012.';
    return null;
  }

  String? get _peopleError => _tried && _step == 1 && _people.isEmpty ? 'Tick at least one person who lives or will live here.' : null;

  String? get _facingError {
    if (!_tried || _step != 2) return null;
    if (_door == null) return 'Set which way the main door faces.';
    if (_alsoBalcony && _balcony == null) return 'Set the balcony facing too, or switch that off.';
    return null;
  }

  bool get _stepComplete => switch (_step) {
    0 => _type != null && _yearValue != null,
    1 => _people.isNotEmpty,
    2 => _door != null && (!_alsoBalcony || _balcony != null),
    _ => true,
  };

  // -- navigation -------------------------------------------------------------

  Future<void> _next() async {
    if (!_stepComplete) {
      setState(() => _tried = true);
      // Bring the first problem into view.
      if (_scroll.hasClients) {
        unawaited(_scroll.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut));
      }
      return;
    }
    if (_step < 3) {
      setState(() {
        _tried = false;
        _step++;
      });
      if (_step == 3 && widget.args.sameHome && !_planChanged) unawaited(_loadPlan());
      if (_scroll.hasClients) _scroll.jumpTo(0);
      await _autosave();
      return;
    }
    await _finish();
  }

  void _back() {
    if (_step == 0) {
      context.canPop() ? context.pop() : context.go(Routes.homeHub);
      return;
    }
    setState(() {
      _tried = false;
      _step--;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _finish() async {
    final input = QuickCheckInput(
      type: _type!,
      completionYear: _yearValue!,
      beforeLiChun: _periodAmbiguous ? _beforeLiChun : null,
      method: _alsoBalcony ? FacingMethod.unsure : FacingMethod.mainDoor,
      facings: _facings,
      people: _people,
      home: _details,
      tenure: _tenure,
    );
    if (!_planChanged && !widget.args.sameHome) {
      // The saved plan belonged to the previous home: do not show it on this one.
      await HomePlanStore.remove();
    }
    final old = widget.args.replacesId;
    if (old != null && old != _draftId) await removeHouseRecord(old);
    if (!mounted) return;
    context.pushReplacement(
      Routes.homeReading,
      extra: HomeReadingArgs(input: input, recordId: _draftId, autoSave: true, planRotationDeg: _rot),
    );
  }

  // -- step 1 helpers ---------------------------------------------------------

  Future<void> _fromListing() async {
    final p = await context.push<QuickCheckPrefill>(
      Routes.listingImport,
      extra: const ListingImportArgs(returnResult: true),
    );
    if (p == null || !mounted) return;
    setState(() => _apply(p));
  }

  String get _listingSummary {
    final bits = [
      if (_type != null) propertyLabel[_type]!,
      if (_yearValue != null) '$_yearValue${_yearApprox ? ' (about)' : ''}',
      if (_listing?.address != null) _listing!.address!,
    ];
    return bits.join(' · ');
  }

  // -- step 3 helpers ---------------------------------------------------------

  Future<void> _compass({bool balcony = false}) async {
    final d = await context.push<double>(Routes.directionCalculator);
    if (d == null || !mounted) return;
    setState(() => balcony ? _balcony = d : _door = d);
  }

  Future<void> _map({bool balcony = false}) async {
    final l = _listing;
    final d = await context.push<double>(
      Routes.mapBearing,
      extra: MapBearingArgs(lat: l?.lat, lng: l?.lng, query: l?.address ?? _address.text.trim(), facingHint: _facingHint),
    );
    if (d == null || !mounted) return;
    setState(() => balcony ? _balcony = d : _door = d);
  }

  // -- step 4 helpers ---------------------------------------------------------

  Future<void> _loadPlan() async {
    final p = await HomePlanStore.load();
    if (mounted) setState(() => _plan = p);
  }

  Future<void> _pick(ImageSource source) async {
    try {
      final x = await ImagePicker().pickImage(source: source, maxWidth: 2400);
      if (x == null) return;
      final bytes = await x.readAsBytes();
      final ext = x.name.contains('.') ? x.name.split('.').last : 'jpg';
      final p = await HomePlanStore.save(bytes, ext: ext, source: source == ImageSource.camera ? 'camera' : 'upload', confirmed: true);
      if (!mounted) return;
      setState(() {
        _plan = p;
        _planChanged = true;
        _rot = 0;
      });
    } catch (_) {
      if (mounted) {
        showInkSnack(
          context,
          source == ImageSource.camera
              ? 'Could not open the camera. You can choose a photo from the gallery instead.'
              : 'Could not open the photo picker.',
        );
      }
    }
  }

  // -- build ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final last = _step == 3;
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Row(
                  children: [
                    InkIconButton(icon: Icons.chevron_left, semanticLabel: _step == 0 ? 'Back' : 'Previous step', onTap: _back),
                    const SizedBox(width: 4),
                    Expanded(child: Text('Read my home', style: InkText.topBar, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    InkIconButton(
                      icon: Icons.close,
                      semanticLabel: 'Close. Your answers are kept as a draft.',
                      onTap: () async {
                        await _autosave();
                        if (context.mounted) context.go(Routes.homeHub);
                      },
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                child: Semantics(
                  liveRegion: true,
                  label: 'Step ${_step + 1} of 4: ${ReadHomeScreen.steps[_step]}',
                  child: ExcludeSemantics(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Step ${_step + 1} of 4', style: InkText.small),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: (_step + 1) / 4,
                            minHeight: 4,
                            color: AppColors.gold2,
                            backgroundColor: AppColors.gold.withValues(alpha: 0.2),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(ReadHomeScreen.steps[_step], style: InkText.h1),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  key: ValueKey('rh-step-$_step'),
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  children: switch (_step) {
                    0 => _where(),
                    1 => _who(),
                    2 => _facing(),
                    _ => _planStep(),
                  },
                ),
              ),
              if (MediaQuery.viewInsetsOf(context).bottom == 0)
                StickyCta(
                  child: Row(
                    children: [
                      if (last) ...[
                        Expanded(
                          child: GhostButton(key: const Key('rh-skip'), label: 'Skip', onPressed: _finish),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        flex: last ? 2 : 1,
                        child: MidnightButton(
                          key: const Key('rh-next'),
                          label: last ? (_plan == null ? 'See my reading' : 'Use plan and see reading') : 'Next',
                          onPressed: _next,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _where() => [
    Text('A listing link fills in most of this. Or just answer two questions.', style: InkText.small),
    const SizedBox(height: 10),
    GhostButton(
      key: const Key('rh-listing'),
      label: _listing == null ? 'Paste a listing link' : 'Use a different listing',
      icon: Icons.link,
      onPressed: _fromListing,
    ),
    if (_listing != null)
      InkstoneCard(
        title: 'From the listing',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_listingSummary, style: InkText.body(weight: FontWeight.w600)),
            if (_listing!.source != null) Text(_listing!.source!, style: InkText.small),
            if (_facingHint != null) Text('The listing says it faces $_facingHint. You will check that in step 3.', style: InkText.small),
            Text('Check the type and year below, then tap Next.', style: InkText.small),
          ],
        ),
      ),
    FieldBlock(
      label: 'Type of home',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ChoicePills<PropertyType>(
            options: [for (final t in PropertyType.values) (t, propertyLabel[t]!)],
            selected: _type,
            onSelected: (t) => setState(() => _type = t),
          ),
          if (_typeError != null) _FieldError(_typeError!),
        ],
      ),
    ),
    const SizedBox(height: 14),
    TextField(
      key: const Key('rh-year'),
      controller: _year,
      keyboardType: TextInputType.number,
      maxLength: 4,
      style: InkText.body(size: 15),
      decoration: InputDecoration(
        labelText: 'Year it was completed (TOP)',
        helperText: 'Sets the Flying Stars period. A listing usually shows it.',
        errorText: _yearError,
        counterText: '',
      ),
      onChanged: (_) => setState(() {
        _yearApprox = false;
        if (!_periodAmbiguous) _beforeLiChun = null;
      }),
    ),
    if (_periodAmbiguous)
      FieldBlock(
        label: 'Completed before 4 February ${_yearValue!}?',
        hint: 'The period changes at Li Chun in ${_yearValue!}. If you are not sure, the reading assumes after.',
        child: ChoicePills<bool?>(
          options: const [(true, 'Before'), (false, 'After'), (null, 'Not sure')],
          selected: _beforeLiChun,
          onSelected: (v) => setState(() => _beforeLiChun = v),
        ),
      ),
    const SizedBox(height: 8),
    _Disclosure(
      key: const Key('rh-more'),
      open: _moreDetails || _address.text.isNotEmpty || _floor.text.isNotEmpty,
      label: 'Address and floor (optional)',
      onTap: () => setState(() => _moreDetails = !_moreDetails),
    ),
    if (_moreDetails || _address.text.isNotEmpty || _floor.text.isNotEmpty) ...[
      const SizedBox(height: 8),
      TextField(
        key: const Key('rh-address'),
        controller: _address,
        style: InkText.body(size: 15),
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(labelText: 'Address or a name for this home', helperText: 'Only used to name the saved reading.'),
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('rh-floor'),
        controller: _floor,
        style: InkText.body(size: 15),
        decoration: const InputDecoration(labelText: 'Floor (for flats)', helperText: 'For the floor-number note. Popular belief, not classical.'),
      ),
    ],
  ];

  List<Widget> _who() => [
    Text(
      'Feng shui follows the people who live and sleep in the home, not whose name is on the deed. Untick anyone who will not live there.',
      style: InkText.small,
    ),
    const SizedBox(height: 8),
    for (final (i, p) in _household.indexed)
      _PersonTick(
        key: Key('rh-person-$i'),
        person: p,
        ticked: _picked.contains(i),
        onChanged: (v) => setState(() => v ? _picked.add(i) : _picked.remove(i)),
      ),
    for (final (i, p) in _extra.indexed)
      _PersonTick(
        key: Key('rh-extra-$i'),
        person: p,
        ticked: true,
        onRemove: () => setState(() => _extra.removeAt(i)),
        onChanged: (_) => setState(() => _extra.removeAt(i)),
      ),
    if (_peopleError != null) _FieldError(_peopleError!),
    const SizedBox(height: 6),
    GhostButton(
      key: const Key('rh-add-person'),
      label: 'Add a person (parent, child, anyone)',
      icon: Icons.person_add_alt,
      onPressed: () async {
        final p = await showModalBottomSheet<KuaPerson>(
          context: context,
          isScrollControlled: true,
          backgroundColor: AppColors.ink2,
          builder: (_) => const QuickEntrySheet(note: 'Kept with this home reading only.'),
        );
        if (p != null && mounted) setState(() => _extra.add(p));
      },
    ),
    FieldBlock(
      label: 'Are you buying, renting or living here?',
      hint: 'Optional. It does not change the reading.',
      child: ChoicePills<Tenure>(
        options: [for (final t in Tenure.values) (t, tenureLabel[t]!)],
        selected: _tenure,
        onSelected: (t) => setState(() => _tenure = _tenure == t ? null : t),
      ),
    ),
  ];

  List<Widget> _facing() => [
    InkstoneCard(
      title: 'Before you measure',
      child: Text(
        'Stand at the main door looking out. Wave the phone in a figure-8 a few times, then hold it flat, '
        'away from metal, magnets and magnetic phone cases.',
        style: InkText.body(size: 15),
      ),
    ),
    if (_facingHint != null)
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text('The listing says $_facingHint. Hint only: please measure.', style: InkText.small),
      ),
    _FacingPicker(
      key: const Key('rh-door'),
      title: 'Main door faces',
      value: _door,
      error: _door == null ? _facingError : null,
      onCompass: () => _compass(),
      onMap: () => _map(),
      onDirection: (d) => setState(() => _door = directionCentreDegrees(d)),
      degreesController: _deg,
      degreesError: _degError,
      onDegrees: (t) {
        final d = double.tryParse(t.trim());
        final ok = d != null && d >= 0 && d < 360;
        setState(() {
          _degError = t.trim().isEmpty || ok ? null : (d == null ? 'Type a number, for example 142.' : 'Use 0 to 359. 360 is north again, so type 0.');
          if (ok) _door = d;
        });
      },
    ),
    if (_type != PropertyType.landed) ...[
      const SizedBox(height: 6),
      SwitchListTile(
        key: const Key('rh-balcony-switch'),
        contentPadding: EdgeInsets.zero,
        value: _alsoBalcony,
        activeThumbColor: AppColors.ink,
        activeTrackColor: AppColors.gold2,
        inactiveThumbColor: AppColors.ivory2,
        inactiveTrackColor: AppColors.field,
        trackOutlineColor: const WidgetStatePropertyAll(AppColors.goldEdge),
        title: Text('Also read the balcony', style: InkText.body()),
        subtitle: Text('Some schools use the balcony or living-room opening for flats. Both readings are shown.', style: InkText.small),
        onChanged: (v) => setState(() => _alsoBalcony = v),
      ),
      if (_alsoBalcony)
        _FacingPicker(
          key: const Key('rh-balcony'),
          title: 'Balcony faces',
          value: _balcony,
          error: _balcony == null && _door != null ? _facingError : null,
          onCompass: () => _compass(balcony: true),
          onMap: () => _map(balcony: true),
          onDirection: (d) => setState(() => _balcony = directionCentreDegrees(d)),
        ),
    ],
  ];

  List<Widget> _planStep() {
    final plan = _plan;
    final preview = plan == null || _door == null
        ? null
        : CurrentHome(
            label: 'Preview',
            facingDegrees: _door!,
            completionYear: _yearValue ?? 2000,
            period: periodForCompletion(_yearValue ?? 2000).period,
            planRotationDeg: _rot,
          );
    return [
      Text(
        'Optional. The reading works without one. With a plan, the nine squares are laid over it so you can see which room gets which star.',
        style: InkText.small,
      ),
      const SizedBox(height: 10),
      ButtonRow(
        first: GhostButton(key: const Key('rh-gallery'), label: 'Choose a photo', icon: Icons.photo_library_outlined, onPressed: () => _pick(ImageSource.gallery)),
        second: GhostButton(key: const Key('rh-camera'), label: 'Take a photo', icon: Icons.photo_camera_outlined, onPressed: () => _pick(ImageSource.camera)),
      ),
      if (preview != null) ...[
        const SizedBox(height: 12),
        FloorPlanOverlay(home: preview, image: File(plan!.file.path)),
        const SizedBox(height: 8),
        Text('Turn the plan until the main door is at the bottom.', style: InkText.body(size: 15, color: AppColors.ivory2)),
        Row(
          children: [
            InkIconButton(icon: Icons.rotate_left, semanticLabel: 'Turn the plan a quarter left', onTap: () => setState(() => _rot = (_rot - 90) % 360)),
            Expanded(
              child: Slider(
                value: _rot,
                min: 0,
                max: 359,
                divisions: 359,
                label: '${_rot.round()}°',
                semanticFormatterCallback: (v) => '${v.round()} degrees',
                onChanged: (v) => setState(() => _rot = v),
              ),
            ),
            InkIconButton(icon: Icons.rotate_right, semanticLabel: 'Turn the plan a quarter right', onTap: () => setState(() => _rot = (_rot + 90) % 360)),
          ],
        ),
        LinkButton(
          label: 'Remove this plan',
          color: AppColors.care,
          onPressed: () async {
            await HomePlanStore.remove();
            if (mounted) {
              setState(() {
                _plan = null;
                _planChanged = true;
              });
            }
          },
        ),
      ],
    ];
  }
}

class _FieldError extends StatelessWidget {
  const _FieldError(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.error_outline, size: 18, color: AppColors.care),
          ),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: InkText.body(size: 14, color: AppColors.care))),
        ],
      ),
    ),
  );
}

class _Disclosure extends StatelessWidget {
  const _Disclosure({super.key, required this.open, required this.label, required this.onTap});
  final bool open;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    expanded: open,
    child: InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Icon(open ? Icons.expand_less : Icons.expand_more, color: AppColors.gold2),
            const SizedBox(width: 6),
            Expanded(child: Text(label, style: InkText.body(weight: FontWeight.w600, color: AppColors.gold2))),
          ],
        ),
      ),
    ),
  );
}

class _PersonTick extends StatelessWidget {
  const _PersonTick({super.key, required this.person, required this.ticked, required this.onChanged, this.onRemove});
  final KuaPerson person;
  final bool ticked;
  final ValueChanged<bool> onChanged;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Material(
      color: ticked ? AppColors.gold2.withValues(alpha: 0.08) : AppColors.cardFill,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: ticked ? AppColors.gold2 : AppColors.goldEdge),
      ),
      clipBehavior: Clip.antiAlias,
      child: onRemove != null
          ? ListTile(
              minTileHeight: 56,
              title: Text(person.name, style: InkText.body(weight: FontWeight.w600)),
              subtitle: Text('${birthLabel(person)} · Kua ${person.kua.kua} · added for this home', style: InkText.small),
              trailing: IconButton(
                tooltip: 'Remove ${shortName(person)}',
                icon: const Icon(Icons.close, color: AppColors.care),
                onPressed: onRemove,
              ),
            )
          : CheckboxListTile(
              value: ticked,
              onChanged: (v) => onChanged(v ?? false),
              controlAffinity: ListTileControlAffinity.leading,
              title: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(person.name, style: InkText.body(weight: FontWeight.w600)),
                  if (person.example) const ExampleBadge(),
                ],
              ),
              subtitle: Text('${birthLabel(person)} · Kua ${person.kua.kua}', style: InkText.small),
            ),
    ),
  );
}

/// One facing: compass and map first, then the eight directions or typed degrees.
class _FacingPicker extends StatelessWidget {
  const _FacingPicker({
    super.key,
    required this.title,
    required this.value,
    required this.onCompass,
    required this.onMap,
    required this.onDirection,
    this.error,
    this.degreesController,
    this.degreesError,
    this.onDegrees,
  });

  final String title;
  final double? value;
  final String? error;
  final VoidCallback onCompass;
  final VoidCallback onMap;
  final ValueChanged<Direction> onDirection;
  final TextEditingController? degreesController;
  final String? degreesError;
  final ValueChanged<String>? onDegrees;

  @override
  Widget build(BuildContext context) {
    final r = value == null ? null : facingFromDegrees(value!);
    return InkstoneCard(
      title: title,
      borderColor: error != null ? AppColors.care : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            child: r == null
                ? Text('Not set yet', style: InkText.body(color: AppColors.ivory2))
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(r.label, style: InkText.body(size: 17, color: AppColors.gold2, weight: FontWeight.w600)),
                      if (r.isLineFacing)
                        Text('Close to a line between two directions. Measure again on site to be sure.', style: InkText.body(size: 14, color: AppColors.care)),
                    ],
                  ),
          ),
          if (error != null) _FieldError(error!),
          const SizedBox(height: 10),
          ButtonRow(
            first: MidnightButton(label: 'Use the compass', icon: Icons.explore_outlined, onPressed: onCompass),
            second: GhostButton(label: 'Pick on a map', icon: Icons.map_outlined, onPressed: onMap),
          ),
          const SizedBox(height: 10),
          Text('Or tap a direction', style: InkText.small),
          const SizedBox(height: 6),
          ChoicePills<Direction>(
            options: [for (final d in compassDirections) (d, directionShort[d]!)],
            selected: r?.direction,
            isSelected: (d) => r != null && r.direction == d,
            onSelected: onDirection,
          ),
          if (degreesController != null) ...[
            const SizedBox(height: 10),
            TextField(
              controller: degreesController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: InkText.body(size: 15),
              decoration: InputDecoration(labelText: 'Or type degrees, 0–359 (0 = north)', errorText: degreesError),
              onChanged: onDegrees,
            ),
          ],
        ],
      ),
    );
  }
}
