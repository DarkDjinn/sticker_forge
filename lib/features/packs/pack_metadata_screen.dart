/// Create a pack or edit its metadata: name, publisher, tray icon, and
/// optional publisher email / website / privacy / license / store URLs.
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../app/di.dart';
import '../../app/theme/tokens.dart';
import '../../common/image_pick.dart' show kStaticPickMaxDimension;
import '../../common/widgets/die_cut_thumbnail.dart';
import '../../common/widgets/stored_image.dart';
import '../../domain/models.dart';
import '../../domain/sticker_specs.dart';
import '../export/sticker_import_service.dart';
import 'providers.dart';
import 'widgets/tray_crop_sheet.dart';

const packMetadataNameField = Key('packMetadataNameField');
const packMetadataPublisherField = Key('packMetadataPublisherField');
const packMetadataEmailField = Key('packMetadataEmailField');
const packMetadataWebsiteField = Key('packMetadataWebsiteField');
const packMetadataPrivacyField = Key('packMetadataPrivacyField');
const packMetadataLicenseField = Key('packMetadataLicenseField');
const packMetadataPlayStoreField = Key('packMetadataPlayStoreField');
const packMetadataAppStoreField = Key('packMetadataAppStoreField');

/// When [packIdentifier] is null the screen creates a new pack; otherwise it
/// edits the existing one.
class PackMetadataScreen extends ConsumerWidget {
  const PackMetadataScreen({super.key, this.packIdentifier});

  final String? packIdentifier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final identifier = packIdentifier;
    if (identifier == null) {
      return const _MetadataForm(existingPack: null);
    }

    final packAsync = ref.watch(packDetailProvider(identifier));
    return packAsync.when(
      data: (pack) {
        if (pack == null) return const _PackGoneScaffold();
        return _MetadataForm(existingPack: pack);
      },
      loading: () => const Scaffold(body: SizedBox.shrink()),
      error: (error, stackTrace) => const _PackGoneScaffold(),
    );
  }
}

/// Shown in edit mode when the pack has vanished (e.g. deleted elsewhere)
/// while this screen was open.
class _PackGoneScaffold extends StatelessWidget {
  const _PackGoneScaffold();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Back',
          onPressed: () => context.go('/'),
        ),
      ),
      body: Center(
        child: Text(
          'This pack is gone',
          style: Theme.of(context).textTheme.bodyLarge,
        ),
      ),
    );
  }
}

class _MetadataForm extends ConsumerStatefulWidget {
  const _MetadataForm({required this.existingPack});

  /// Null in create mode; the pack being edited otherwise.
  final StickerPack? existingPack;

  @override
  ConsumerState<_MetadataForm> createState() => _MetadataFormState();
}

class _MetadataFormState extends ConsumerState<_MetadataForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _publisherController;
  late final TextEditingController _emailController;
  late final TextEditingController _websiteController;
  late final TextEditingController _privacyController;
  late final TextEditingController _licenseController;
  late final TextEditingController _playStoreController;
  late final TextEditingController _appStoreController;

  final _linksController = ExpansibleController();
  bool _submitting = false;
  bool _trayWorking = false;
  late String _trayImagePath;
  Uint8List? _pendingTrayBytes;
  bool _isAnimated = false;

  bool get _isEditing => widget.existingPack != null;

  @override
  void initState() {
    super.initState();
    final pack = widget.existingPack;
    _nameController = TextEditingController(text: pack?.name ?? '');
    _publisherController = TextEditingController(text: pack?.publisher ?? '');
    _emailController = TextEditingController(text: pack?.publisherEmail ?? '');
    _websiteController = TextEditingController(
      text: pack?.publisherWebsite ?? '',
    );
    _privacyController = TextEditingController(
      text: pack?.privacyPolicyWebsite ?? '',
    );
    _licenseController = TextEditingController(
      text: pack?.licenseAgreementWebsite ?? '',
    );
    _playStoreController = TextEditingController(
      text: pack?.playStoreLink ?? '',
    );
    _appStoreController = TextEditingController(
      text: pack?.iosAppStoreLink ?? '',
    );
    _trayImagePath = pack?.trayImagePath ?? '';
  }

  @override
  void dispose() {
    _linksController.dispose();
    _nameController.dispose();
    _publisherController.dispose();
    _emailController.dispose();
    _websiteController.dispose();
    _privacyController.dispose();
    _licenseController.dispose();
    _playStoreController.dispose();
    _appStoreController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final isValid = _formKey.currentState?.validate() ?? false;
    if (!isValid) {
      if (_optionalEmail(_emailController.text) != null ||
          [
            _websiteController,
            _privacyController,
            _licenseController,
            _playStoreController,
            _appStoreController,
          ].any((field) => _optionalLink(field.text) != null)) {
        _linksController.expand();
      }
      return;
    }

    final name = _nameController.text.trim();
    final publisher = _publisherController.text.trim();
    final publisherEmail = _nullIfBlank(_emailController.text);
    final publisherWebsite = _nullIfBlank(_websiteController.text);
    final privacyPolicyWebsite = _nullIfBlank(_privacyController.text);
    final licenseAgreementWebsite = _nullIfBlank(_licenseController.text);
    final playStoreLink = _nullIfBlank(_playStoreController.text);
    final iosAppStoreLink = _nullIfBlank(_appStoreController.text);

    setState(() => _submitting = true);
    try {
      final existingPack = widget.existingPack;
      if (existingPack != null) {
        await ref
            .read(packDaoProvider)
            .updatePackMetadata(
              existingPack.identifier,
              name: name,
              publisher: publisher,
              publisherEmail: publisherEmail ?? '',
              publisherWebsite: publisherWebsite ?? '',
              privacyPolicyWebsite: privacyPolicyWebsite ?? '',
              licenseAgreementWebsite: licenseAgreementWebsite ?? '',
              playStoreLink: playStoreLink ?? '',
              iosAppStoreLink: iosAppStoreLink ?? '',
            );
        if (!mounted) return;
        context.pop();
      } else {
        final now = DateTime.now().toUtc();
        final pack = StickerPack(
          identifier: const Uuid().v4(),
          name: name,
          publisher: publisher,
          trayImagePath: '',
          isAnimated: _isAnimated,
          imageDataVersion: 1,
          createdAt: now,
          updatedAt: now,
          stickers: const [],
          publisherEmail: publisherEmail,
          publisherWebsite: publisherWebsite,
          privacyPolicyWebsite: privacyPolicyWebsite,
          licenseAgreementWebsite: licenseAgreementWebsite,
          playStoreLink: playStoreLink,
          iosAppStoreLink: iosAppStoreLink,
        );
        await ref.read(packDaoProvider).createPack(pack);
        final pendingTray = _pendingTrayBytes;
        if (pendingTray != null) {
          try {
            final path = await ref
                .read(stickerImportServiceProvider)
                .generateTrayFromImage(
                  packIdentifier: pack.identifier,
                  imageBytes: pendingTray,
                );
            await ref
                .read(packDaoProvider)
                .updatePackMetadata(pack.identifier, trayImagePath: path);
          } on StickerImportException catch (error) {
            if (mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(error.message)));
            }
          }
        }
        if (!mounted) return;
        context.pushReplacementNamed(
          'packDetail',
          pathParameters: {'id': pack.identifier},
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _changeTrayIcon() async {
    if (_trayWorking) return;

    setState(() => _trayWorking = true);
    try {
      final bytes = await ref
          .read(imagePickServiceProvider)
          .pickImageBytes(maxDimension: kStaticPickMaxDimension);
      if (bytes == null || !mounted) return;

      final cropped = await showTrayCropSheet(
        context: context,
        imageBytes: bytes,
      );
      if (cropped == null || !mounted) return;

      final existingPack = widget.existingPack;
      if (existingPack == null) {
        setState(() => _pendingTrayBytes = cropped);
        return;
      }

      final path = await ref
          .read(stickerImportServiceProvider)
          .generateTrayFromImage(
            packIdentifier: existingPack.identifier,
            imageBytes: cropped,
          );
      await ref
          .read(packDaoProvider)
          .updatePackMetadata(existingPack.identifier, trayImagePath: path);
      if (!mounted) return;
      setState(() => _trayImagePath = path);
    } on StickerImportException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    } finally {
      if (mounted) setState(() => _trayWorking = false);
    }
  }

  String? _requiredName(String? value) {
    if ((value ?? '').trim().isEmpty) return 'Give this pack a name';
    return null;
  }

  String? _requiredPublisher(String? value) {
    if ((value ?? '').trim().isEmpty) return 'Add a publisher name';
    return null;
  }

  String? _optionalEmail(String? value) {
    final trimmed = (value ?? '').trim();
    if (trimmed.isEmpty) return null;
    if (!StickerSpecs.emailPattern.hasMatch(trimmed)) {
      return 'Publisher email must look like name@example.com';
    }
    return null;
  }

  String? _optionalLink(String? value) {
    final trimmed = (value ?? '').trim();
    if (trimmed.isEmpty) return null;
    if (!StickerSpecs.linkPattern.hasMatch(trimmed)) {
      return 'Website must start with http:// or https://';
    }
    return null;
  }

  static String? _nullIfBlank(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  Widget? _buildCounter(
    BuildContext context, {
    required int currentLength,
    required bool isFocused,
    required int? maxLength,
  }) {
    if (maxLength == null || currentLength < maxLength * 0.8) return null;
    return Text(
      '$currentLength/$maxLength',
      style: Theme.of(context).textTheme.labelSmall,
    );
  }

  @override
  Widget build(BuildContext context) {
    final existingPack = widget.existingPack;

    return Scaffold(
      appBar: AppBar(title: Text(_isEditing ? 'Pack details' : 'New pack')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppLayout.formWidth),
            child: Form(
              key: _formKey,
              child: Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(AppSpacing.x4),
                      child: Column(
                        children: [
                          _FormSections(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const _SectionHeading('Pack details'),
                                const SizedBox(height: AppSpacing.x4),
                                TextFormField(
                                  key: packMetadataNameField,
                                  controller: _nameController,
                                  decoration: const InputDecoration(
                                    labelText: 'Name *',
                                  ),
                                  maxLength: StickerSpecs.maxNameLength,
                                  buildCounter: _buildCounter,
                                  textInputAction: TextInputAction.next,
                                  validator: _requiredName,
                                ),
                                const SizedBox(height: AppSpacing.x4),
                                TextFormField(
                                  key: packMetadataPublisherField,
                                  controller: _publisherController,
                                  decoration: const InputDecoration(
                                    labelText: 'Publisher *',
                                  ),
                                  maxLength: StickerSpecs.maxPublisherLength,
                                  buildCounter: _buildCounter,
                                  textInputAction: TextInputAction.next,
                                  validator: _requiredPublisher,
                                ),
                                if (!_isEditing) ...[
                                  const SizedBox(height: AppSpacing.x4),
                                  SwitchListTile(
                                    contentPadding: EdgeInsets.zero,
                                    value: _isAnimated,
                                    onChanged: (value) =>
                                        setState(() => _isAnimated = value),
                                    title: const Text('Animated pack'),
                                    subtitle: const Text(
                                      "WhatsApp packs are all-static or all-animated — "
                                      "this can't be changed after the pack is created.",
                                    ),
                                  ),
                                ],
                                const SizedBox(height: AppSpacing.x6),
                                const _SectionHeading('Pack artwork'),
                                const SizedBox(height: AppSpacing.x4),
                                _TraySection(
                                  seedId:
                                      existingPack?.identifier ?? 'new-pack',
                                  trayImagePath: _trayImagePath,
                                  trayImageVersion:
                                      existingPack?.imageDataVersion,
                                  previewBytes: _pendingTrayBytes,
                                  working: _trayWorking,
                                  onChangeIcon: _changeTrayIcon,
                                ),
                                const SizedBox(height: AppSpacing.x6),
                                ExpansionTile(
                                  controller: _linksController,
                                  maintainState: true,
                                  tilePadding: EdgeInsets.zero,
                                  title: const Text('Publisher links'),
                                  subtitle: const Text(
                                    'Optional contact and store links',
                                  ),
                                  children: [
                                    TextFormField(
                                      key: packMetadataEmailField,
                                      controller: _emailController,
                                      decoration: const InputDecoration(
                                        labelText: 'Email',
                                      ),
                                      keyboardType: TextInputType.emailAddress,
                                      textInputAction: TextInputAction.next,
                                      validator: _optionalEmail,
                                    ),
                                    const SizedBox(height: AppSpacing.x4),
                                    TextFormField(
                                      key: packMetadataWebsiteField,
                                      controller: _websiteController,
                                      decoration: const InputDecoration(
                                        labelText: 'Website',
                                      ),
                                      keyboardType: TextInputType.url,
                                      textInputAction: TextInputAction.next,
                                      validator: _optionalLink,
                                    ),
                                    const SizedBox(height: AppSpacing.x4),
                                    TextFormField(
                                      key: packMetadataPrivacyField,
                                      controller: _privacyController,
                                      decoration: const InputDecoration(
                                        labelText: 'Privacy policy',
                                      ),
                                      keyboardType: TextInputType.url,
                                      textInputAction: TextInputAction.next,
                                      validator: _optionalLink,
                                    ),
                                    const SizedBox(height: AppSpacing.x4),
                                    TextFormField(
                                      key: packMetadataLicenseField,
                                      controller: _licenseController,
                                      decoration: const InputDecoration(
                                        labelText: 'License agreement',
                                      ),
                                      keyboardType: TextInputType.url,
                                      textInputAction: TextInputAction.next,
                                      validator: _optionalLink,
                                    ),
                                    const SizedBox(height: AppSpacing.x4),
                                    TextFormField(
                                      key: packMetadataPlayStoreField,
                                      controller: _playStoreController,
                                      decoration: const InputDecoration(
                                        labelText: 'Play Store',
                                      ),
                                      keyboardType: TextInputType.url,
                                      textInputAction: TextInputAction.next,
                                      validator: _optionalLink,
                                    ),
                                    const SizedBox(height: AppSpacing.x4),
                                    TextFormField(
                                      key: packMetadataAppStoreField,
                                      controller: _appStoreController,
                                      decoration: const InputDecoration(
                                        labelText: 'App Store',
                                      ),
                                      keyboardType: TextInputType.url,
                                      textInputAction: TextInputAction.done,
                                      validator: _optionalLink,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.x4),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _submitting ? null : _submit,
                        child: Text(_isEditing ? 'Save' : 'Create pack'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Surface grouping the editable pack fields.
class _FormSections extends StatelessWidget {
  const _FormSections({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.x1,
        vertical: AppSpacing.x2,
      ),
      child: child,
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(label, style: Theme.of(context).textTheme.titleLarge);
  }
}

/// Current tray preview plus the add/change action. Create mode may pass
/// [previewBytes] for a pick that has not been written to disk yet.
class _TraySection extends StatelessWidget {
  const _TraySection({
    required this.seedId,
    required this.trayImagePath,
    required this.trayImageVersion,
    required this.working,
    required this.onChangeIcon,
    this.previewBytes,
  });

  final String seedId;
  final String trayImagePath;

  /// The pack's `imageDataVersion`; null in create mode before the pack
  /// exists. See [StoredImage.version].
  final int? trayImageVersion;
  final Uint8List? previewBytes;
  final bool working;
  final VoidCallback onChangeIcon;

  @override
  Widget build(BuildContext context) {
    final hasPreview = previewBytes != null || trayImagePath.isNotEmpty;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: AppSpacing.x12,
          height: AppSpacing.x12,
          child: DieCutThumbnail(
            seedId: seedId,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (previewBytes != null)
                  Image.memory(
                    previewBytes!,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) => Icon(
                      Icons.image_outlined,
                      color: context.colors.inkMuted,
                    ),
                  )
                else if (trayImagePath.isEmpty)
                  Icon(Icons.image_outlined, color: context.colors.inkMuted)
                else
                  StoredImage(
                    path: trayImagePath,
                    version: trayImageVersion,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) => Icon(
                      Icons.image_outlined,
                      color: context.colors.inkMuted,
                    ),
                  ),
                if (working)
                  ColoredBox(
                    color: context.colors.ink.withValues(alpha: 0.32),
                    child: const Center(
                      child: SizedBox(
                        width: AppSpacing.x5,
                        height: AppSpacing.x5,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.x4),
        Expanded(
          child: TextButton(
            onPressed: working ? null : onChangeIcon,
            child: Text(hasPreview ? 'Change icon' : 'Add icon'),
          ),
        ),
      ],
    );
  }
}
