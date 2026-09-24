// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class $StickerPacksTable extends StickerPacks
    with TableInfo<$StickerPacksTable, StickerPackRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $StickerPacksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _identifierMeta = const VerificationMeta(
    'identifier',
  );
  @override
  late final GeneratedColumn<String> identifier = GeneratedColumn<String>(
    'identifier',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _publisherMeta = const VerificationMeta(
    'publisher',
  );
  @override
  late final GeneratedColumn<String> publisher = GeneratedColumn<String>(
    'publisher',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _trayImagePathMeta = const VerificationMeta(
    'trayImagePath',
  );
  @override
  late final GeneratedColumn<String> trayImagePath = GeneratedColumn<String>(
    'tray_image_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _isAnimatedMeta = const VerificationMeta(
    'isAnimated',
  );
  @override
  late final GeneratedColumn<bool> isAnimated = GeneratedColumn<bool>(
    'is_animated',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_animated" IN (0, 1))',
    ),
  );
  static const VerificationMeta _imageDataVersionMeta = const VerificationMeta(
    'imageDataVersion',
  );
  @override
  late final GeneratedColumn<int> imageDataVersion = GeneratedColumn<int>(
    'image_data_version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _publisherEmailMeta = const VerificationMeta(
    'publisherEmail',
  );
  @override
  late final GeneratedColumn<String> publisherEmail = GeneratedColumn<String>(
    'publisher_email',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _publisherWebsiteMeta = const VerificationMeta(
    'publisherWebsite',
  );
  @override
  late final GeneratedColumn<String> publisherWebsite = GeneratedColumn<String>(
    'publisher_website',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _privacyPolicyWebsiteMeta =
      const VerificationMeta('privacyPolicyWebsite');
  @override
  late final GeneratedColumn<String> privacyPolicyWebsite =
      GeneratedColumn<String>(
        'privacy_policy_website',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _licenseAgreementWebsiteMeta =
      const VerificationMeta('licenseAgreementWebsite');
  @override
  late final GeneratedColumn<String> licenseAgreementWebsite =
      GeneratedColumn<String>(
        'license_agreement_website',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _playStoreLinkMeta = const VerificationMeta(
    'playStoreLink',
  );
  @override
  late final GeneratedColumn<String> playStoreLink = GeneratedColumn<String>(
    'play_store_link',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _iosAppStoreLinkMeta = const VerificationMeta(
    'iosAppStoreLink',
  );
  @override
  late final GeneratedColumn<String> iosAppStoreLink = GeneratedColumn<String>(
    'ios_app_store_link',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    identifier,
    name,
    publisher,
    trayImagePath,
    isAnimated,
    imageDataVersion,
    createdAt,
    updatedAt,
    publisherEmail,
    publisherWebsite,
    privacyPolicyWebsite,
    licenseAgreementWebsite,
    playStoreLink,
    iosAppStoreLink,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sticker_packs';
  @override
  VerificationContext validateIntegrity(
    Insertable<StickerPackRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('identifier')) {
      context.handle(
        _identifierMeta,
        identifier.isAcceptableOrUnknown(data['identifier']!, _identifierMeta),
      );
    } else if (isInserting) {
      context.missing(_identifierMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('publisher')) {
      context.handle(
        _publisherMeta,
        publisher.isAcceptableOrUnknown(data['publisher']!, _publisherMeta),
      );
    } else if (isInserting) {
      context.missing(_publisherMeta);
    }
    if (data.containsKey('tray_image_path')) {
      context.handle(
        _trayImagePathMeta,
        trayImagePath.isAcceptableOrUnknown(
          data['tray_image_path']!,
          _trayImagePathMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_trayImagePathMeta);
    }
    if (data.containsKey('is_animated')) {
      context.handle(
        _isAnimatedMeta,
        isAnimated.isAcceptableOrUnknown(data['is_animated']!, _isAnimatedMeta),
      );
    } else if (isInserting) {
      context.missing(_isAnimatedMeta);
    }
    if (data.containsKey('image_data_version')) {
      context.handle(
        _imageDataVersionMeta,
        imageDataVersion.isAcceptableOrUnknown(
          data['image_data_version']!,
          _imageDataVersionMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('publisher_email')) {
      context.handle(
        _publisherEmailMeta,
        publisherEmail.isAcceptableOrUnknown(
          data['publisher_email']!,
          _publisherEmailMeta,
        ),
      );
    }
    if (data.containsKey('publisher_website')) {
      context.handle(
        _publisherWebsiteMeta,
        publisherWebsite.isAcceptableOrUnknown(
          data['publisher_website']!,
          _publisherWebsiteMeta,
        ),
      );
    }
    if (data.containsKey('privacy_policy_website')) {
      context.handle(
        _privacyPolicyWebsiteMeta,
        privacyPolicyWebsite.isAcceptableOrUnknown(
          data['privacy_policy_website']!,
          _privacyPolicyWebsiteMeta,
        ),
      );
    }
    if (data.containsKey('license_agreement_website')) {
      context.handle(
        _licenseAgreementWebsiteMeta,
        licenseAgreementWebsite.isAcceptableOrUnknown(
          data['license_agreement_website']!,
          _licenseAgreementWebsiteMeta,
        ),
      );
    }
    if (data.containsKey('play_store_link')) {
      context.handle(
        _playStoreLinkMeta,
        playStoreLink.isAcceptableOrUnknown(
          data['play_store_link']!,
          _playStoreLinkMeta,
        ),
      );
    }
    if (data.containsKey('ios_app_store_link')) {
      context.handle(
        _iosAppStoreLinkMeta,
        iosAppStoreLink.isAcceptableOrUnknown(
          data['ios_app_store_link']!,
          _iosAppStoreLinkMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {identifier};
  @override
  StickerPackRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return StickerPackRow(
      identifier: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}identifier'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      publisher: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}publisher'],
      )!,
      trayImagePath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tray_image_path'],
      )!,
      isAnimated: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}is_animated'],
      )!,
      imageDataVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}image_data_version'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
      publisherEmail: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}publisher_email'],
      ),
      publisherWebsite: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}publisher_website'],
      ),
      privacyPolicyWebsite: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}privacy_policy_website'],
      ),
      licenseAgreementWebsite: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}license_agreement_website'],
      ),
      playStoreLink: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}play_store_link'],
      ),
      iosAppStoreLink: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ios_app_store_link'],
      ),
    );
  }

  @override
  $StickerPacksTable createAlias(String alias) {
    return $StickerPacksTable(attachedDatabase, alias);
  }
}

class StickerPackRow extends DataClass implements Insertable<StickerPackRow> {
  final String identifier;
  final String name;
  final String publisher;
  final String trayImagePath;
  final bool isAnimated;

  /// Bumped on every content mutation (see [PackDao]). WhatsApp on Android
  /// only refreshes a cached pack when this value increases.
  final int imageDataVersion;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Optional WhatsApp pack-info fields. Empty string is stored as null.
  final String? publisherEmail;
  final String? publisherWebsite;
  final String? privacyPolicyWebsite;
  final String? licenseAgreementWebsite;
  final String? playStoreLink;
  final String? iosAppStoreLink;
  const StickerPackRow({
    required this.identifier,
    required this.name,
    required this.publisher,
    required this.trayImagePath,
    required this.isAnimated,
    required this.imageDataVersion,
    required this.createdAt,
    required this.updatedAt,
    this.publisherEmail,
    this.publisherWebsite,
    this.privacyPolicyWebsite,
    this.licenseAgreementWebsite,
    this.playStoreLink,
    this.iosAppStoreLink,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['identifier'] = Variable<String>(identifier);
    map['name'] = Variable<String>(name);
    map['publisher'] = Variable<String>(publisher);
    map['tray_image_path'] = Variable<String>(trayImagePath);
    map['is_animated'] = Variable<bool>(isAnimated);
    map['image_data_version'] = Variable<int>(imageDataVersion);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    if (!nullToAbsent || publisherEmail != null) {
      map['publisher_email'] = Variable<String>(publisherEmail);
    }
    if (!nullToAbsent || publisherWebsite != null) {
      map['publisher_website'] = Variable<String>(publisherWebsite);
    }
    if (!nullToAbsent || privacyPolicyWebsite != null) {
      map['privacy_policy_website'] = Variable<String>(privacyPolicyWebsite);
    }
    if (!nullToAbsent || licenseAgreementWebsite != null) {
      map['license_agreement_website'] = Variable<String>(
        licenseAgreementWebsite,
      );
    }
    if (!nullToAbsent || playStoreLink != null) {
      map['play_store_link'] = Variable<String>(playStoreLink);
    }
    if (!nullToAbsent || iosAppStoreLink != null) {
      map['ios_app_store_link'] = Variable<String>(iosAppStoreLink);
    }
    return map;
  }

  StickerPacksCompanion toCompanion(bool nullToAbsent) {
    return StickerPacksCompanion(
      identifier: Value(identifier),
      name: Value(name),
      publisher: Value(publisher),
      trayImagePath: Value(trayImagePath),
      isAnimated: Value(isAnimated),
      imageDataVersion: Value(imageDataVersion),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
      publisherEmail: publisherEmail == null && nullToAbsent
          ? const Value.absent()
          : Value(publisherEmail),
      publisherWebsite: publisherWebsite == null && nullToAbsent
          ? const Value.absent()
          : Value(publisherWebsite),
      privacyPolicyWebsite: privacyPolicyWebsite == null && nullToAbsent
          ? const Value.absent()
          : Value(privacyPolicyWebsite),
      licenseAgreementWebsite: licenseAgreementWebsite == null && nullToAbsent
          ? const Value.absent()
          : Value(licenseAgreementWebsite),
      playStoreLink: playStoreLink == null && nullToAbsent
          ? const Value.absent()
          : Value(playStoreLink),
      iosAppStoreLink: iosAppStoreLink == null && nullToAbsent
          ? const Value.absent()
          : Value(iosAppStoreLink),
    );
  }

  factory StickerPackRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return StickerPackRow(
      identifier: serializer.fromJson<String>(json['identifier']),
      name: serializer.fromJson<String>(json['name']),
      publisher: serializer.fromJson<String>(json['publisher']),
      trayImagePath: serializer.fromJson<String>(json['trayImagePath']),
      isAnimated: serializer.fromJson<bool>(json['isAnimated']),
      imageDataVersion: serializer.fromJson<int>(json['imageDataVersion']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
      publisherEmail: serializer.fromJson<String?>(json['publisherEmail']),
      publisherWebsite: serializer.fromJson<String?>(json['publisherWebsite']),
      privacyPolicyWebsite: serializer.fromJson<String?>(
        json['privacyPolicyWebsite'],
      ),
      licenseAgreementWebsite: serializer.fromJson<String?>(
        json['licenseAgreementWebsite'],
      ),
      playStoreLink: serializer.fromJson<String?>(json['playStoreLink']),
      iosAppStoreLink: serializer.fromJson<String?>(json['iosAppStoreLink']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'identifier': serializer.toJson<String>(identifier),
      'name': serializer.toJson<String>(name),
      'publisher': serializer.toJson<String>(publisher),
      'trayImagePath': serializer.toJson<String>(trayImagePath),
      'isAnimated': serializer.toJson<bool>(isAnimated),
      'imageDataVersion': serializer.toJson<int>(imageDataVersion),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
      'publisherEmail': serializer.toJson<String?>(publisherEmail),
      'publisherWebsite': serializer.toJson<String?>(publisherWebsite),
      'privacyPolicyWebsite': serializer.toJson<String?>(privacyPolicyWebsite),
      'licenseAgreementWebsite': serializer.toJson<String?>(
        licenseAgreementWebsite,
      ),
      'playStoreLink': serializer.toJson<String?>(playStoreLink),
      'iosAppStoreLink': serializer.toJson<String?>(iosAppStoreLink),
    };
  }

  StickerPackRow copyWith({
    String? identifier,
    String? name,
    String? publisher,
    String? trayImagePath,
    bool? isAnimated,
    int? imageDataVersion,
    DateTime? createdAt,
    DateTime? updatedAt,
    Value<String?> publisherEmail = const Value.absent(),
    Value<String?> publisherWebsite = const Value.absent(),
    Value<String?> privacyPolicyWebsite = const Value.absent(),
    Value<String?> licenseAgreementWebsite = const Value.absent(),
    Value<String?> playStoreLink = const Value.absent(),
    Value<String?> iosAppStoreLink = const Value.absent(),
  }) => StickerPackRow(
    identifier: identifier ?? this.identifier,
    name: name ?? this.name,
    publisher: publisher ?? this.publisher,
    trayImagePath: trayImagePath ?? this.trayImagePath,
    isAnimated: isAnimated ?? this.isAnimated,
    imageDataVersion: imageDataVersion ?? this.imageDataVersion,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    publisherEmail: publisherEmail.present
        ? publisherEmail.value
        : this.publisherEmail,
    publisherWebsite: publisherWebsite.present
        ? publisherWebsite.value
        : this.publisherWebsite,
    privacyPolicyWebsite: privacyPolicyWebsite.present
        ? privacyPolicyWebsite.value
        : this.privacyPolicyWebsite,
    licenseAgreementWebsite: licenseAgreementWebsite.present
        ? licenseAgreementWebsite.value
        : this.licenseAgreementWebsite,
    playStoreLink: playStoreLink.present
        ? playStoreLink.value
        : this.playStoreLink,
    iosAppStoreLink: iosAppStoreLink.present
        ? iosAppStoreLink.value
        : this.iosAppStoreLink,
  );
  StickerPackRow copyWithCompanion(StickerPacksCompanion data) {
    return StickerPackRow(
      identifier: data.identifier.present
          ? data.identifier.value
          : this.identifier,
      name: data.name.present ? data.name.value : this.name,
      publisher: data.publisher.present ? data.publisher.value : this.publisher,
      trayImagePath: data.trayImagePath.present
          ? data.trayImagePath.value
          : this.trayImagePath,
      isAnimated: data.isAnimated.present
          ? data.isAnimated.value
          : this.isAnimated,
      imageDataVersion: data.imageDataVersion.present
          ? data.imageDataVersion.value
          : this.imageDataVersion,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      publisherEmail: data.publisherEmail.present
          ? data.publisherEmail.value
          : this.publisherEmail,
      publisherWebsite: data.publisherWebsite.present
          ? data.publisherWebsite.value
          : this.publisherWebsite,
      privacyPolicyWebsite: data.privacyPolicyWebsite.present
          ? data.privacyPolicyWebsite.value
          : this.privacyPolicyWebsite,
      licenseAgreementWebsite: data.licenseAgreementWebsite.present
          ? data.licenseAgreementWebsite.value
          : this.licenseAgreementWebsite,
      playStoreLink: data.playStoreLink.present
          ? data.playStoreLink.value
          : this.playStoreLink,
      iosAppStoreLink: data.iosAppStoreLink.present
          ? data.iosAppStoreLink.value
          : this.iosAppStoreLink,
    );
  }

  @override
  String toString() {
    return (StringBuffer('StickerPackRow(')
          ..write('identifier: $identifier, ')
          ..write('name: $name, ')
          ..write('publisher: $publisher, ')
          ..write('trayImagePath: $trayImagePath, ')
          ..write('isAnimated: $isAnimated, ')
          ..write('imageDataVersion: $imageDataVersion, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('publisherEmail: $publisherEmail, ')
          ..write('publisherWebsite: $publisherWebsite, ')
          ..write('privacyPolicyWebsite: $privacyPolicyWebsite, ')
          ..write('licenseAgreementWebsite: $licenseAgreementWebsite, ')
          ..write('playStoreLink: $playStoreLink, ')
          ..write('iosAppStoreLink: $iosAppStoreLink')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    identifier,
    name,
    publisher,
    trayImagePath,
    isAnimated,
    imageDataVersion,
    createdAt,
    updatedAt,
    publisherEmail,
    publisherWebsite,
    privacyPolicyWebsite,
    licenseAgreementWebsite,
    playStoreLink,
    iosAppStoreLink,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is StickerPackRow &&
          other.identifier == this.identifier &&
          other.name == this.name &&
          other.publisher == this.publisher &&
          other.trayImagePath == this.trayImagePath &&
          other.isAnimated == this.isAnimated &&
          other.imageDataVersion == this.imageDataVersion &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt &&
          other.publisherEmail == this.publisherEmail &&
          other.publisherWebsite == this.publisherWebsite &&
          other.privacyPolicyWebsite == this.privacyPolicyWebsite &&
          other.licenseAgreementWebsite == this.licenseAgreementWebsite &&
          other.playStoreLink == this.playStoreLink &&
          other.iosAppStoreLink == this.iosAppStoreLink);
}

class StickerPacksCompanion extends UpdateCompanion<StickerPackRow> {
  final Value<String> identifier;
  final Value<String> name;
  final Value<String> publisher;
  final Value<String> trayImagePath;
  final Value<bool> isAnimated;
  final Value<int> imageDataVersion;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<String?> publisherEmail;
  final Value<String?> publisherWebsite;
  final Value<String?> privacyPolicyWebsite;
  final Value<String?> licenseAgreementWebsite;
  final Value<String?> playStoreLink;
  final Value<String?> iosAppStoreLink;
  final Value<int> rowid;
  const StickerPacksCompanion({
    this.identifier = const Value.absent(),
    this.name = const Value.absent(),
    this.publisher = const Value.absent(),
    this.trayImagePath = const Value.absent(),
    this.isAnimated = const Value.absent(),
    this.imageDataVersion = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.publisherEmail = const Value.absent(),
    this.publisherWebsite = const Value.absent(),
    this.privacyPolicyWebsite = const Value.absent(),
    this.licenseAgreementWebsite = const Value.absent(),
    this.playStoreLink = const Value.absent(),
    this.iosAppStoreLink = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  StickerPacksCompanion.insert({
    required String identifier,
    required String name,
    required String publisher,
    required String trayImagePath,
    required bool isAnimated,
    this.imageDataVersion = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.publisherEmail = const Value.absent(),
    this.publisherWebsite = const Value.absent(),
    this.privacyPolicyWebsite = const Value.absent(),
    this.licenseAgreementWebsite = const Value.absent(),
    this.playStoreLink = const Value.absent(),
    this.iosAppStoreLink = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : identifier = Value(identifier),
       name = Value(name),
       publisher = Value(publisher),
       trayImagePath = Value(trayImagePath),
       isAnimated = Value(isAnimated),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<StickerPackRow> custom({
    Expression<String>? identifier,
    Expression<String>? name,
    Expression<String>? publisher,
    Expression<String>? trayImagePath,
    Expression<bool>? isAnimated,
    Expression<int>? imageDataVersion,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<String>? publisherEmail,
    Expression<String>? publisherWebsite,
    Expression<String>? privacyPolicyWebsite,
    Expression<String>? licenseAgreementWebsite,
    Expression<String>? playStoreLink,
    Expression<String>? iosAppStoreLink,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (identifier != null) 'identifier': identifier,
      if (name != null) 'name': name,
      if (publisher != null) 'publisher': publisher,
      if (trayImagePath != null) 'tray_image_path': trayImagePath,
      if (isAnimated != null) 'is_animated': isAnimated,
      if (imageDataVersion != null) 'image_data_version': imageDataVersion,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (publisherEmail != null) 'publisher_email': publisherEmail,
      if (publisherWebsite != null) 'publisher_website': publisherWebsite,
      if (privacyPolicyWebsite != null)
        'privacy_policy_website': privacyPolicyWebsite,
      if (licenseAgreementWebsite != null)
        'license_agreement_website': licenseAgreementWebsite,
      if (playStoreLink != null) 'play_store_link': playStoreLink,
      if (iosAppStoreLink != null) 'ios_app_store_link': iosAppStoreLink,
      if (rowid != null) 'rowid': rowid,
    });
  }

  StickerPacksCompanion copyWith({
    Value<String>? identifier,
    Value<String>? name,
    Value<String>? publisher,
    Value<String>? trayImagePath,
    Value<bool>? isAnimated,
    Value<int>? imageDataVersion,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
    Value<String?>? publisherEmail,
    Value<String?>? publisherWebsite,
    Value<String?>? privacyPolicyWebsite,
    Value<String?>? licenseAgreementWebsite,
    Value<String?>? playStoreLink,
    Value<String?>? iosAppStoreLink,
    Value<int>? rowid,
  }) {
    return StickerPacksCompanion(
      identifier: identifier ?? this.identifier,
      name: name ?? this.name,
      publisher: publisher ?? this.publisher,
      trayImagePath: trayImagePath ?? this.trayImagePath,
      isAnimated: isAnimated ?? this.isAnimated,
      imageDataVersion: imageDataVersion ?? this.imageDataVersion,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      publisherEmail: publisherEmail ?? this.publisherEmail,
      publisherWebsite: publisherWebsite ?? this.publisherWebsite,
      privacyPolicyWebsite: privacyPolicyWebsite ?? this.privacyPolicyWebsite,
      licenseAgreementWebsite:
          licenseAgreementWebsite ?? this.licenseAgreementWebsite,
      playStoreLink: playStoreLink ?? this.playStoreLink,
      iosAppStoreLink: iosAppStoreLink ?? this.iosAppStoreLink,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (identifier.present) {
      map['identifier'] = Variable<String>(identifier.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (publisher.present) {
      map['publisher'] = Variable<String>(publisher.value);
    }
    if (trayImagePath.present) {
      map['tray_image_path'] = Variable<String>(trayImagePath.value);
    }
    if (isAnimated.present) {
      map['is_animated'] = Variable<bool>(isAnimated.value);
    }
    if (imageDataVersion.present) {
      map['image_data_version'] = Variable<int>(imageDataVersion.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (publisherEmail.present) {
      map['publisher_email'] = Variable<String>(publisherEmail.value);
    }
    if (publisherWebsite.present) {
      map['publisher_website'] = Variable<String>(publisherWebsite.value);
    }
    if (privacyPolicyWebsite.present) {
      map['privacy_policy_website'] = Variable<String>(
        privacyPolicyWebsite.value,
      );
    }
    if (licenseAgreementWebsite.present) {
      map['license_agreement_website'] = Variable<String>(
        licenseAgreementWebsite.value,
      );
    }
    if (playStoreLink.present) {
      map['play_store_link'] = Variable<String>(playStoreLink.value);
    }
    if (iosAppStoreLink.present) {
      map['ios_app_store_link'] = Variable<String>(iosAppStoreLink.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('StickerPacksCompanion(')
          ..write('identifier: $identifier, ')
          ..write('name: $name, ')
          ..write('publisher: $publisher, ')
          ..write('trayImagePath: $trayImagePath, ')
          ..write('isAnimated: $isAnimated, ')
          ..write('imageDataVersion: $imageDataVersion, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('publisherEmail: $publisherEmail, ')
          ..write('publisherWebsite: $publisherWebsite, ')
          ..write('privacyPolicyWebsite: $privacyPolicyWebsite, ')
          ..write('licenseAgreementWebsite: $licenseAgreementWebsite, ')
          ..write('playStoreLink: $playStoreLink, ')
          ..write('iosAppStoreLink: $iosAppStoreLink, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $StickersTable extends Stickers
    with TableInfo<$StickersTable, StickerRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $StickersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _packIdentifierMeta = const VerificationMeta(
    'packIdentifier',
  );
  @override
  late final GeneratedColumn<String> packIdentifier = GeneratedColumn<String>(
    'pack_identifier',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES sticker_packs (identifier) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _filePathMeta = const VerificationMeta(
    'filePath',
  );
  @override
  late final GeneratedColumn<String> filePath = GeneratedColumn<String>(
    'file_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _emojisMeta = const VerificationMeta('emojis');
  @override
  late final GeneratedColumn<String> emojis = GeneratedColumn<String>(
    'emojis',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _accessibilityTextMeta = const VerificationMeta(
    'accessibilityText',
  );
  @override
  late final GeneratedColumn<String> accessibilityText =
      GeneratedColumn<String>(
        'accessibility_text',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _sortOrderMeta = const VerificationMeta(
    'sortOrder',
  );
  @override
  late final GeneratedColumn<int> sortOrder = GeneratedColumn<int>(
    'sort_order',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _projectJsonMeta = const VerificationMeta(
    'projectJson',
  );
  @override
  late final GeneratedColumn<String> projectJson = GeneratedColumn<String>(
    'project_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    packIdentifier,
    filePath,
    emojis,
    accessibilityText,
    sortOrder,
    projectJson,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'stickers';
  @override
  VerificationContext validateIntegrity(
    Insertable<StickerRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('pack_identifier')) {
      context.handle(
        _packIdentifierMeta,
        packIdentifier.isAcceptableOrUnknown(
          data['pack_identifier']!,
          _packIdentifierMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_packIdentifierMeta);
    }
    if (data.containsKey('file_path')) {
      context.handle(
        _filePathMeta,
        filePath.isAcceptableOrUnknown(data['file_path']!, _filePathMeta),
      );
    } else if (isInserting) {
      context.missing(_filePathMeta);
    }
    if (data.containsKey('emojis')) {
      context.handle(
        _emojisMeta,
        emojis.isAcceptableOrUnknown(data['emojis']!, _emojisMeta),
      );
    } else if (isInserting) {
      context.missing(_emojisMeta);
    }
    if (data.containsKey('accessibility_text')) {
      context.handle(
        _accessibilityTextMeta,
        accessibilityText.isAcceptableOrUnknown(
          data['accessibility_text']!,
          _accessibilityTextMeta,
        ),
      );
    }
    if (data.containsKey('sort_order')) {
      context.handle(
        _sortOrderMeta,
        sortOrder.isAcceptableOrUnknown(data['sort_order']!, _sortOrderMeta),
      );
    } else if (isInserting) {
      context.missing(_sortOrderMeta);
    }
    if (data.containsKey('project_json')) {
      context.handle(
        _projectJsonMeta,
        projectJson.isAcceptableOrUnknown(
          data['project_json']!,
          _projectJsonMeta,
        ),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  StickerRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return StickerRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      packIdentifier: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}pack_identifier'],
      )!,
      filePath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}file_path'],
      )!,
      emojis: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}emojis'],
      )!,
      accessibilityText: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}accessibility_text'],
      ),
      sortOrder: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sort_order'],
      )!,
      projectJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}project_json'],
      ),
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      ),
    );
  }

  @override
  $StickersTable createAlias(String alias) {
    return $StickersTable(attachedDatabase, alias);
  }
}

class StickerRow extends DataClass implements Insertable<StickerRow> {
  final String id;
  final String packIdentifier;
  final String filePath;

  /// JSON-encoded `List<String>`; drift has no native list column type.
  final String emojis;
  final String? accessibilityText;
  final int sortOrder;
  final String? projectJson;

  /// UTC instant the row was last written (see [PackDao]); UI image caches
  /// use it to detect in-place file rewrites. Null for pre-v4 rows.
  final DateTime? updatedAt;
  const StickerRow({
    required this.id,
    required this.packIdentifier,
    required this.filePath,
    required this.emojis,
    this.accessibilityText,
    required this.sortOrder,
    this.projectJson,
    this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['pack_identifier'] = Variable<String>(packIdentifier);
    map['file_path'] = Variable<String>(filePath);
    map['emojis'] = Variable<String>(emojis);
    if (!nullToAbsent || accessibilityText != null) {
      map['accessibility_text'] = Variable<String>(accessibilityText);
    }
    map['sort_order'] = Variable<int>(sortOrder);
    if (!nullToAbsent || projectJson != null) {
      map['project_json'] = Variable<String>(projectJson);
    }
    if (!nullToAbsent || updatedAt != null) {
      map['updated_at'] = Variable<DateTime>(updatedAt);
    }
    return map;
  }

  StickersCompanion toCompanion(bool nullToAbsent) {
    return StickersCompanion(
      id: Value(id),
      packIdentifier: Value(packIdentifier),
      filePath: Value(filePath),
      emojis: Value(emojis),
      accessibilityText: accessibilityText == null && nullToAbsent
          ? const Value.absent()
          : Value(accessibilityText),
      sortOrder: Value(sortOrder),
      projectJson: projectJson == null && nullToAbsent
          ? const Value.absent()
          : Value(projectJson),
      updatedAt: updatedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(updatedAt),
    );
  }

  factory StickerRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return StickerRow(
      id: serializer.fromJson<String>(json['id']),
      packIdentifier: serializer.fromJson<String>(json['packIdentifier']),
      filePath: serializer.fromJson<String>(json['filePath']),
      emojis: serializer.fromJson<String>(json['emojis']),
      accessibilityText: serializer.fromJson<String?>(
        json['accessibilityText'],
      ),
      sortOrder: serializer.fromJson<int>(json['sortOrder']),
      projectJson: serializer.fromJson<String?>(json['projectJson']),
      updatedAt: serializer.fromJson<DateTime?>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'packIdentifier': serializer.toJson<String>(packIdentifier),
      'filePath': serializer.toJson<String>(filePath),
      'emojis': serializer.toJson<String>(emojis),
      'accessibilityText': serializer.toJson<String?>(accessibilityText),
      'sortOrder': serializer.toJson<int>(sortOrder),
      'projectJson': serializer.toJson<String?>(projectJson),
      'updatedAt': serializer.toJson<DateTime?>(updatedAt),
    };
  }

  StickerRow copyWith({
    String? id,
    String? packIdentifier,
    String? filePath,
    String? emojis,
    Value<String?> accessibilityText = const Value.absent(),
    int? sortOrder,
    Value<String?> projectJson = const Value.absent(),
    Value<DateTime?> updatedAt = const Value.absent(),
  }) => StickerRow(
    id: id ?? this.id,
    packIdentifier: packIdentifier ?? this.packIdentifier,
    filePath: filePath ?? this.filePath,
    emojis: emojis ?? this.emojis,
    accessibilityText: accessibilityText.present
        ? accessibilityText.value
        : this.accessibilityText,
    sortOrder: sortOrder ?? this.sortOrder,
    projectJson: projectJson.present ? projectJson.value : this.projectJson,
    updatedAt: updatedAt.present ? updatedAt.value : this.updatedAt,
  );
  StickerRow copyWithCompanion(StickersCompanion data) {
    return StickerRow(
      id: data.id.present ? data.id.value : this.id,
      packIdentifier: data.packIdentifier.present
          ? data.packIdentifier.value
          : this.packIdentifier,
      filePath: data.filePath.present ? data.filePath.value : this.filePath,
      emojis: data.emojis.present ? data.emojis.value : this.emojis,
      accessibilityText: data.accessibilityText.present
          ? data.accessibilityText.value
          : this.accessibilityText,
      sortOrder: data.sortOrder.present ? data.sortOrder.value : this.sortOrder,
      projectJson: data.projectJson.present
          ? data.projectJson.value
          : this.projectJson,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('StickerRow(')
          ..write('id: $id, ')
          ..write('packIdentifier: $packIdentifier, ')
          ..write('filePath: $filePath, ')
          ..write('emojis: $emojis, ')
          ..write('accessibilityText: $accessibilityText, ')
          ..write('sortOrder: $sortOrder, ')
          ..write('projectJson: $projectJson, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    packIdentifier,
    filePath,
    emojis,
    accessibilityText,
    sortOrder,
    projectJson,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is StickerRow &&
          other.id == this.id &&
          other.packIdentifier == this.packIdentifier &&
          other.filePath == this.filePath &&
          other.emojis == this.emojis &&
          other.accessibilityText == this.accessibilityText &&
          other.sortOrder == this.sortOrder &&
          other.projectJson == this.projectJson &&
          other.updatedAt == this.updatedAt);
}

class StickersCompanion extends UpdateCompanion<StickerRow> {
  final Value<String> id;
  final Value<String> packIdentifier;
  final Value<String> filePath;
  final Value<String> emojis;
  final Value<String?> accessibilityText;
  final Value<int> sortOrder;
  final Value<String?> projectJson;
  final Value<DateTime?> updatedAt;
  final Value<int> rowid;
  const StickersCompanion({
    this.id = const Value.absent(),
    this.packIdentifier = const Value.absent(),
    this.filePath = const Value.absent(),
    this.emojis = const Value.absent(),
    this.accessibilityText = const Value.absent(),
    this.sortOrder = const Value.absent(),
    this.projectJson = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  StickersCompanion.insert({
    required String id,
    required String packIdentifier,
    required String filePath,
    required String emojis,
    this.accessibilityText = const Value.absent(),
    required int sortOrder,
    this.projectJson = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       packIdentifier = Value(packIdentifier),
       filePath = Value(filePath),
       emojis = Value(emojis),
       sortOrder = Value(sortOrder);
  static Insertable<StickerRow> custom({
    Expression<String>? id,
    Expression<String>? packIdentifier,
    Expression<String>? filePath,
    Expression<String>? emojis,
    Expression<String>? accessibilityText,
    Expression<int>? sortOrder,
    Expression<String>? projectJson,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (packIdentifier != null) 'pack_identifier': packIdentifier,
      if (filePath != null) 'file_path': filePath,
      if (emojis != null) 'emojis': emojis,
      if (accessibilityText != null) 'accessibility_text': accessibilityText,
      if (sortOrder != null) 'sort_order': sortOrder,
      if (projectJson != null) 'project_json': projectJson,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  StickersCompanion copyWith({
    Value<String>? id,
    Value<String>? packIdentifier,
    Value<String>? filePath,
    Value<String>? emojis,
    Value<String?>? accessibilityText,
    Value<int>? sortOrder,
    Value<String?>? projectJson,
    Value<DateTime?>? updatedAt,
    Value<int>? rowid,
  }) {
    return StickersCompanion(
      id: id ?? this.id,
      packIdentifier: packIdentifier ?? this.packIdentifier,
      filePath: filePath ?? this.filePath,
      emojis: emojis ?? this.emojis,
      accessibilityText: accessibilityText ?? this.accessibilityText,
      sortOrder: sortOrder ?? this.sortOrder,
      projectJson: projectJson ?? this.projectJson,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (packIdentifier.present) {
      map['pack_identifier'] = Variable<String>(packIdentifier.value);
    }
    if (filePath.present) {
      map['file_path'] = Variable<String>(filePath.value);
    }
    if (emojis.present) {
      map['emojis'] = Variable<String>(emojis.value);
    }
    if (accessibilityText.present) {
      map['accessibility_text'] = Variable<String>(accessibilityText.value);
    }
    if (sortOrder.present) {
      map['sort_order'] = Variable<int>(sortOrder.value);
    }
    if (projectJson.present) {
      map['project_json'] = Variable<String>(projectJson.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('StickersCompanion(')
          ..write('id: $id, ')
          ..write('packIdentifier: $packIdentifier, ')
          ..write('filePath: $filePath, ')
          ..write('emojis: $emojis, ')
          ..write('accessibilityText: $accessibilityText, ')
          ..write('sortOrder: $sortOrder, ')
          ..write('projectJson: $projectJson, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $StickerPacksTable stickerPacks = $StickerPacksTable(this);
  late final $StickersTable stickers = $StickersTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [stickerPacks, stickers];
  @override
  StreamQueryUpdateRules get streamUpdateRules => const StreamQueryUpdateRules([
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'sticker_packs',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('stickers', kind: UpdateKind.delete)],
    ),
  ]);
}

typedef $$StickerPacksTableCreateCompanionBuilder =
    StickerPacksCompanion Function({
      required String identifier,
      required String name,
      required String publisher,
      required String trayImagePath,
      required bool isAnimated,
      Value<int> imageDataVersion,
      required DateTime createdAt,
      required DateTime updatedAt,
      Value<String?> publisherEmail,
      Value<String?> publisherWebsite,
      Value<String?> privacyPolicyWebsite,
      Value<String?> licenseAgreementWebsite,
      Value<String?> playStoreLink,
      Value<String?> iosAppStoreLink,
      Value<int> rowid,
    });
typedef $$StickerPacksTableUpdateCompanionBuilder =
    StickerPacksCompanion Function({
      Value<String> identifier,
      Value<String> name,
      Value<String> publisher,
      Value<String> trayImagePath,
      Value<bool> isAnimated,
      Value<int> imageDataVersion,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
      Value<String?> publisherEmail,
      Value<String?> publisherWebsite,
      Value<String?> privacyPolicyWebsite,
      Value<String?> licenseAgreementWebsite,
      Value<String?> playStoreLink,
      Value<String?> iosAppStoreLink,
      Value<int> rowid,
    });

final class $$StickerPacksTableReferences
    extends BaseReferences<_$AppDatabase, $StickerPacksTable, StickerPackRow> {
  $$StickerPacksTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$StickersTable, List<StickerRow>>
  _stickersRefsTable(_$AppDatabase db) => MultiTypedResultKey.fromTable(
    db.stickers,
    aliasName: 'sticker_packs__identifier__stickers__pack_identifier',
  );

  $$StickersTableProcessedTableManager get stickersRefs {
    final manager = $$StickersTableTableManager($_db, $_db.stickers).filter(
      (f) => f.packIdentifier.identifier.sqlEquals(
        $_itemColumn<String>('identifier')!,
      ),
    );

    final cache = $_typedResult.readTableOrNull(_stickersRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$StickerPacksTableFilterComposer
    extends Composer<_$AppDatabase, $StickerPacksTable> {
  $$StickerPacksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get identifier => $composableBuilder(
    column: $table.identifier,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get publisher => $composableBuilder(
    column: $table.publisher,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get trayImagePath => $composableBuilder(
    column: $table.trayImagePath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isAnimated => $composableBuilder(
    column: $table.isAnimated,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get imageDataVersion => $composableBuilder(
    column: $table.imageDataVersion,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get publisherEmail => $composableBuilder(
    column: $table.publisherEmail,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get publisherWebsite => $composableBuilder(
    column: $table.publisherWebsite,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get privacyPolicyWebsite => $composableBuilder(
    column: $table.privacyPolicyWebsite,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get licenseAgreementWebsite => $composableBuilder(
    column: $table.licenseAgreementWebsite,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get playStoreLink => $composableBuilder(
    column: $table.playStoreLink,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get iosAppStoreLink => $composableBuilder(
    column: $table.iosAppStoreLink,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> stickersRefs(
    Expression<bool> Function($$StickersTableFilterComposer f) f,
  ) {
    final $$StickersTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.identifier,
      referencedTable: $db.stickers,
      getReferencedColumn: (t) => t.packIdentifier,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$StickersTableFilterComposer(
            $db: $db,
            $table: $db.stickers,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$StickerPacksTableOrderingComposer
    extends Composer<_$AppDatabase, $StickerPacksTable> {
  $$StickerPacksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get identifier => $composableBuilder(
    column: $table.identifier,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get publisher => $composableBuilder(
    column: $table.publisher,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get trayImagePath => $composableBuilder(
    column: $table.trayImagePath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isAnimated => $composableBuilder(
    column: $table.isAnimated,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get imageDataVersion => $composableBuilder(
    column: $table.imageDataVersion,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get publisherEmail => $composableBuilder(
    column: $table.publisherEmail,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get publisherWebsite => $composableBuilder(
    column: $table.publisherWebsite,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get privacyPolicyWebsite => $composableBuilder(
    column: $table.privacyPolicyWebsite,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get licenseAgreementWebsite => $composableBuilder(
    column: $table.licenseAgreementWebsite,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get playStoreLink => $composableBuilder(
    column: $table.playStoreLink,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get iosAppStoreLink => $composableBuilder(
    column: $table.iosAppStoreLink,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$StickerPacksTableAnnotationComposer
    extends Composer<_$AppDatabase, $StickerPacksTable> {
  $$StickerPacksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get identifier => $composableBuilder(
    column: $table.identifier,
    builder: (column) => column,
  );

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get publisher =>
      $composableBuilder(column: $table.publisher, builder: (column) => column);

  GeneratedColumn<String> get trayImagePath => $composableBuilder(
    column: $table.trayImagePath,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get isAnimated => $composableBuilder(
    column: $table.isAnimated,
    builder: (column) => column,
  );

  GeneratedColumn<int> get imageDataVersion => $composableBuilder(
    column: $table.imageDataVersion,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<String> get publisherEmail => $composableBuilder(
    column: $table.publisherEmail,
    builder: (column) => column,
  );

  GeneratedColumn<String> get publisherWebsite => $composableBuilder(
    column: $table.publisherWebsite,
    builder: (column) => column,
  );

  GeneratedColumn<String> get privacyPolicyWebsite => $composableBuilder(
    column: $table.privacyPolicyWebsite,
    builder: (column) => column,
  );

  GeneratedColumn<String> get licenseAgreementWebsite => $composableBuilder(
    column: $table.licenseAgreementWebsite,
    builder: (column) => column,
  );

  GeneratedColumn<String> get playStoreLink => $composableBuilder(
    column: $table.playStoreLink,
    builder: (column) => column,
  );

  GeneratedColumn<String> get iosAppStoreLink => $composableBuilder(
    column: $table.iosAppStoreLink,
    builder: (column) => column,
  );

  Expression<T> stickersRefs<T extends Object>(
    Expression<T> Function($$StickersTableAnnotationComposer a) f,
  ) {
    final $$StickersTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.identifier,
      referencedTable: $db.stickers,
      getReferencedColumn: (t) => t.packIdentifier,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$StickersTableAnnotationComposer(
            $db: $db,
            $table: $db.stickers,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$StickerPacksTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $StickerPacksTable,
          StickerPackRow,
          $$StickerPacksTableFilterComposer,
          $$StickerPacksTableOrderingComposer,
          $$StickerPacksTableAnnotationComposer,
          $$StickerPacksTableCreateCompanionBuilder,
          $$StickerPacksTableUpdateCompanionBuilder,
          (StickerPackRow, $$StickerPacksTableReferences),
          StickerPackRow,
          PrefetchHooks Function({bool stickersRefs})
        > {
  $$StickerPacksTableTableManager(_$AppDatabase db, $StickerPacksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$StickerPacksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$StickerPacksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$StickerPacksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> identifier = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> publisher = const Value.absent(),
                Value<String> trayImagePath = const Value.absent(),
                Value<bool> isAnimated = const Value.absent(),
                Value<int> imageDataVersion = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<String?> publisherEmail = const Value.absent(),
                Value<String?> publisherWebsite = const Value.absent(),
                Value<String?> privacyPolicyWebsite = const Value.absent(),
                Value<String?> licenseAgreementWebsite = const Value.absent(),
                Value<String?> playStoreLink = const Value.absent(),
                Value<String?> iosAppStoreLink = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => StickerPacksCompanion(
                identifier: identifier,
                name: name,
                publisher: publisher,
                trayImagePath: trayImagePath,
                isAnimated: isAnimated,
                imageDataVersion: imageDataVersion,
                createdAt: createdAt,
                updatedAt: updatedAt,
                publisherEmail: publisherEmail,
                publisherWebsite: publisherWebsite,
                privacyPolicyWebsite: privacyPolicyWebsite,
                licenseAgreementWebsite: licenseAgreementWebsite,
                playStoreLink: playStoreLink,
                iosAppStoreLink: iosAppStoreLink,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String identifier,
                required String name,
                required String publisher,
                required String trayImagePath,
                required bool isAnimated,
                Value<int> imageDataVersion = const Value.absent(),
                required DateTime createdAt,
                required DateTime updatedAt,
                Value<String?> publisherEmail = const Value.absent(),
                Value<String?> publisherWebsite = const Value.absent(),
                Value<String?> privacyPolicyWebsite = const Value.absent(),
                Value<String?> licenseAgreementWebsite = const Value.absent(),
                Value<String?> playStoreLink = const Value.absent(),
                Value<String?> iosAppStoreLink = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => StickerPacksCompanion.insert(
                identifier: identifier,
                name: name,
                publisher: publisher,
                trayImagePath: trayImagePath,
                isAnimated: isAnimated,
                imageDataVersion: imageDataVersion,
                createdAt: createdAt,
                updatedAt: updatedAt,
                publisherEmail: publisherEmail,
                publisherWebsite: publisherWebsite,
                privacyPolicyWebsite: privacyPolicyWebsite,
                licenseAgreementWebsite: licenseAgreementWebsite,
                playStoreLink: playStoreLink,
                iosAppStoreLink: iosAppStoreLink,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$StickerPacksTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({stickersRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (stickersRefs) db.stickers],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (stickersRefs)
                    await $_getPrefetchedData<
                      StickerPackRow,
                      $StickerPacksTable,
                      StickerRow
                    >(
                      currentTable: table,
                      referencedTable: $$StickerPacksTableReferences
                          ._stickersRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$StickerPacksTableReferences(
                            db,
                            table,
                            p0,
                          ).stickersRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) =>
                          referencedItems.where(
                            (e) => e.packIdentifier == item.identifier,
                          ),
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$StickerPacksTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $StickerPacksTable,
      StickerPackRow,
      $$StickerPacksTableFilterComposer,
      $$StickerPacksTableOrderingComposer,
      $$StickerPacksTableAnnotationComposer,
      $$StickerPacksTableCreateCompanionBuilder,
      $$StickerPacksTableUpdateCompanionBuilder,
      (StickerPackRow, $$StickerPacksTableReferences),
      StickerPackRow,
      PrefetchHooks Function({bool stickersRefs})
    >;
typedef $$StickersTableCreateCompanionBuilder = StickersCompanion Function({
  required String id,
  required String packIdentifier,
  required String filePath,
  required String emojis,
  Value<String?> accessibilityText,
  required int sortOrder,
  Value<String?> projectJson,
  Value<DateTime?> updatedAt,
  Value<int> rowid,
});
typedef $$StickersTableUpdateCompanionBuilder = StickersCompanion Function({
  Value<String> id,
  Value<String> packIdentifier,
  Value<String> filePath,
  Value<String> emojis,
  Value<String?> accessibilityText,
  Value<int> sortOrder,
  Value<String?> projectJson,
  Value<DateTime?> updatedAt,
  Value<int> rowid,
});

final class $$StickersTableReferences
    extends BaseReferences<_$AppDatabase, $StickersTable, StickerRow> {
  $$StickersTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $StickerPacksTable _packIdentifierTable(_$AppDatabase db) => db
      .stickerPacks
      .createAlias('stickers__pack_identifier__sticker_packs__identifier');

  $$StickerPacksTableProcessedTableManager get packIdentifier {
    final $_column = $_itemColumn<String>('pack_identifier')!;

    final manager = $$StickerPacksTableTableManager(
      $_db,
      $_db.stickerPacks,
    ).filter((f) => f.identifier.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_packIdentifierTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$StickersTableFilterComposer
    extends Composer<_$AppDatabase, $StickersTable> {
  $$StickersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get filePath => $composableBuilder(
    column: $table.filePath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get emojis => $composableBuilder(
    column: $table.emojis,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get accessibilityText => $composableBuilder(
    column: $table.accessibilityText,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sortOrder => $composableBuilder(
    column: $table.sortOrder,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get projectJson => $composableBuilder(
    column: $table.projectJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  $$StickerPacksTableFilterComposer get packIdentifier {
    final $$StickerPacksTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.packIdentifier,
      referencedTable: $db.stickerPacks,
      getReferencedColumn: (t) => t.identifier,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$StickerPacksTableFilterComposer(
            $db: $db,
            $table: $db.stickerPacks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$StickersTableOrderingComposer
    extends Composer<_$AppDatabase, $StickersTable> {
  $$StickersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get filePath => $composableBuilder(
    column: $table.filePath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get emojis => $composableBuilder(
    column: $table.emojis,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get accessibilityText => $composableBuilder(
    column: $table.accessibilityText,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sortOrder => $composableBuilder(
    column: $table.sortOrder,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get projectJson => $composableBuilder(
    column: $table.projectJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  $$StickerPacksTableOrderingComposer get packIdentifier {
    final $$StickerPacksTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.packIdentifier,
      referencedTable: $db.stickerPacks,
      getReferencedColumn: (t) => t.identifier,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$StickerPacksTableOrderingComposer(
            $db: $db,
            $table: $db.stickerPacks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$StickersTableAnnotationComposer
    extends Composer<_$AppDatabase, $StickersTable> {
  $$StickersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get filePath =>
      $composableBuilder(column: $table.filePath, builder: (column) => column);

  GeneratedColumn<String> get emojis =>
      $composableBuilder(column: $table.emojis, builder: (column) => column);

  GeneratedColumn<String> get accessibilityText => $composableBuilder(
    column: $table.accessibilityText,
    builder: (column) => column,
  );

  GeneratedColumn<int> get sortOrder =>
      $composableBuilder(column: $table.sortOrder, builder: (column) => column);

  GeneratedColumn<String> get projectJson => $composableBuilder(
    column: $table.projectJson,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  $$StickerPacksTableAnnotationComposer get packIdentifier {
    final $$StickerPacksTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.packIdentifier,
      referencedTable: $db.stickerPacks,
      getReferencedColumn: (t) => t.identifier,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$StickerPacksTableAnnotationComposer(
            $db: $db,
            $table: $db.stickerPacks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$StickersTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $StickersTable,
          StickerRow,
          $$StickersTableFilterComposer,
          $$StickersTableOrderingComposer,
          $$StickersTableAnnotationComposer,
          $$StickersTableCreateCompanionBuilder,
          $$StickersTableUpdateCompanionBuilder,
          (StickerRow, $$StickersTableReferences),
          StickerRow,
          PrefetchHooks Function({bool packIdentifier})
        > {
  $$StickersTableTableManager(_$AppDatabase db, $StickersTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$StickersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$StickersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$StickersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> packIdentifier = const Value.absent(),
                Value<String> filePath = const Value.absent(),
                Value<String> emojis = const Value.absent(),
                Value<String?> accessibilityText = const Value.absent(),
                Value<int> sortOrder = const Value.absent(),
                Value<String?> projectJson = const Value.absent(),
                Value<DateTime?> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => StickersCompanion(
                id: id,
                packIdentifier: packIdentifier,
                filePath: filePath,
                emojis: emojis,
                accessibilityText: accessibilityText,
                sortOrder: sortOrder,
                projectJson: projectJson,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String packIdentifier,
                required String filePath,
                required String emojis,
                Value<String?> accessibilityText = const Value.absent(),
                required int sortOrder,
                Value<String?> projectJson = const Value.absent(),
                Value<DateTime?> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => StickersCompanion.insert(
                id: id,
                packIdentifier: packIdentifier,
                filePath: filePath,
                emojis: emojis,
                accessibilityText: accessibilityText,
                sortOrder: sortOrder,
                projectJson: projectJson,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable(table),
                  $$StickersTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({packIdentifier = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (packIdentifier) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.packIdentifier,
                        referencedTable: $$StickersTableReferences
                            ._packIdentifierTable(db),
                        referencedColumn: $$StickersTableReferences
                            ._packIdentifierTable(db)
                            .identifier,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$StickersTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $StickersTable,
      StickerRow,
      $$StickersTableFilterComposer,
      $$StickersTableOrderingComposer,
      $$StickersTableAnnotationComposer,
      $$StickersTableCreateCompanionBuilder,
      $$StickersTableUpdateCompanionBuilder,
      (StickerRow, $$StickersTableReferences),
      StickerRow,
      PrefetchHooks Function({bool packIdentifier})
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$StickerPacksTableTableManager get stickerPacks =>
      $$StickerPacksTableTableManager(_db, _db.stickerPacks);
  $$StickersTableTableManager get stickers =>
      $$StickersTableTableManager(_db, _db.stickers);
}
