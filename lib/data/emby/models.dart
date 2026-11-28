/// Emby / Jellyfin wire models. Field names follow the server's PascalCase JSON.
/// Only fields the UI uses are decoded; the raw map is kept for forward compat.
library;

int? _int(Object? v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);
double? _dbl(Object? v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);
String? _str(Object? v) => v?.toString();
List<T> _list<T>(Object? v, T Function(Map<String, dynamic>) f) => v is List ? v.whereType<Map>().map((e) => f(e.cast<String, dynamic>())).toList() : <T>[];

const ticksPerSecond = 10000000;
Duration ticksToDuration(int? t) => Duration(microseconds: (t ?? 0) ~/ 10);
int durationToTicks(Duration d) => d.inMicroseconds * 10;

class UserData {
  UserData(this.raw)
    : played = raw['Played'] == true,
      isFavorite = raw['IsFavorite'] == true,
      playbackPositionTicks = _int(raw['PlaybackPositionTicks']) ?? 0,
      playedPercentage = _dbl(raw['PlayedPercentage']),
      unplayedItemCount = _int(raw['UnplayedItemCount']),
      playCount = _int(raw['PlayCount']) ?? 0;
  final Map<String, dynamic> raw;
  final bool played, isFavorite;
  final int playbackPositionTicks, playCount;
  final double? playedPercentage;
  final int? unplayedItemCount;
}

class MediaStream {
  MediaStream(this.raw)
    : index = _int(raw['Index']) ?? 0,
      type = _str(raw['Type']) ?? '',
      codec = _str(raw['Codec']),
      language = _str(raw['Language']),
      title = _str(raw['Title']),
      displayTitle = _str(raw['DisplayTitle']),
      isDefault = raw['IsDefault'] == true,
      isForced = raw['IsForced'] == true,
      isExternal = raw['IsExternal'] == true,
      isTextSubtitleStream = raw['IsTextSubtitleStream'] == true,
      deliveryUrl = _str(raw['DeliveryUrl']),
      deliveryMethod = _str(raw['DeliveryMethod']),
      path = _str(raw['Path']),
      width = _int(raw['Width']),
      height = _int(raw['Height']),
      bitRate = _int(raw['BitRate']),
      bitDepth = _int(raw['BitDepth']),
      channels = _int(raw['Channels']),
      channelLayout = _str(raw['ChannelLayout']),
      sampleRate = _int(raw['SampleRate']),
      profile = _str(raw['Profile']),
      level = _dbl(raw['Level']),
      videoRange = _str(raw['VideoRange']),
      videoRangeType = _str(raw['VideoRangeType']),
      extendedVideoType = _str(raw['ExtendedVideoType']),
      extendedVideoSubTypeDescription = _str(raw['ExtendedVideoSubTypeDescription']),
      averageFrameRate = _dbl(raw['AverageFrameRate']) ?? _dbl(raw['RealFrameRate']),
      pixelFormat = _str(raw['PixelFormat']),
      colorPrimaries = _str(raw['ColorPrimaries']),
      colorTransfer = _str(raw['ColorTransfer']),
      isInterlaced = raw['IsInterlaced'] == true,
      refFrames = _int(raw['RefFrames']);
  final Map<String, dynamic> raw;
  final int index;
  final String type;
  final String? codec, language, title, displayTitle, deliveryUrl, deliveryMethod, path, channelLayout, profile;
  final String? videoRange, videoRangeType, extendedVideoType, extendedVideoSubTypeDescription, pixelFormat;
  final String? colorPrimaries, colorTransfer;
  final bool isDefault, isForced, isExternal, isTextSubtitleStream, isInterlaced;
  final int? width, height, bitRate, bitDepth, channels, sampleRate, refFrames;
  final double? level, averageFrameRate;

  bool get isVideo => type == 'Video';
  bool get isAudio => type == 'Audio';
  bool get isSubtitle => type == 'Subtitle';

  String get label {
    final t = displayTitle ?? title;
    if (t != null && t.isNotEmpty) return t;
    return [language, codec?.toUpperCase()].whereType<String>().join(' ');
  }

  bool get isHdr {
    final r = '${videoRange ?? ''} ${videoRangeType ?? ''} ${extendedVideoType ?? ''}'.toLowerCase();
    return r.contains('hdr') || r.contains('dovi') || r.contains('dolby') || r.contains('hlg');
  }

  bool get isDolbyVision {
    final r = '${videoRangeType ?? ''} ${extendedVideoType ?? ''}'.toLowerCase();
    return r.contains('dovi') || r.contains('dolby');
  }
}

class MediaSource {
  MediaSource(this.raw)
    : id = _str(raw['Id']) ?? '',
      name = _str(raw['Name']),
      path = _str(raw['Path']),
      container = _str(raw['Container']),
      size = _int(raw['Size']),
      bitrate = _int(raw['Bitrate']),
      runTimeTicks = _int(raw['RunTimeTicks']),
      supportsDirectPlay = raw['SupportsDirectPlay'] == true,
      supportsDirectStream = raw['SupportsDirectStream'] != false,
      supportsTranscoding = raw['SupportsTranscoding'] != false,
      directStreamUrl = _str(raw['DirectStreamUrl']),
      transcodingUrl = _str(raw['TranscodingUrl']),
      liveStreamId = _str(raw['LiveStreamId']),
      requiresClosing = raw['RequiresClosing'] == true,
      mediaStreams = _list(raw['MediaStreams'], MediaStream.new);
  final Map<String, dynamic> raw;
  final String id;
  final String? name, path, container, directStreamUrl, transcodingUrl, liveStreamId;
  final int? size, bitrate, runTimeTicks;
  final bool supportsDirectPlay, supportsDirectStream, supportsTranscoding, requiresClosing;
  final List<MediaStream> mediaStreams;

  MediaStream? get video => mediaStreams.where((s) => s.isVideo).firstOrNull;
  List<MediaStream> get audios => mediaStreams.where((s) => s.isAudio).toList();
  List<MediaStream> get subtitles => mediaStreams.where((s) => s.isSubtitle).toList();
  bool get isStrm => (path ?? '').toLowerCase().endsWith('.strm') || (container ?? '').toLowerCase() == 'strm';
}

class Person {
  Person(this.raw) : id = _str(raw['Id']) ?? '', name = _str(raw['Name']) ?? '', role = _str(raw['Role']), type = _str(raw['Type']), primaryImageTag = _str(raw['PrimaryImageTag']);
  final Map<String, dynamic> raw;
  final String id, name;
  final String? role, type, primaryImageTag;
}

class Chapter {
  Chapter(this.raw) : name = _str(raw['Name']), startTicks = _int(raw['StartPositionTicks']) ?? 0, markerType = _str(raw['MarkerType']);
  final Map<String, dynamic> raw;
  final String? name, markerType;
  final int startTicks;
}

class MediaItem {
  MediaItem(this.raw)
    : id = _str(raw['Id']) ?? '',
      name = _str(raw['Name']) ?? '',
      type = _str(raw['Type']) ?? '',
      collectionType = _str(raw['CollectionType']),
      overview = _str(raw['Overview']),
      productionYear = _int(raw['ProductionYear']),
      premiereDate = _str(raw['PremiereDate']),
      dateCreated = _str(raw['DateCreated']),
      communityRating = _dbl(raw['CommunityRating']),
      officialRating = _str(raw['OfficialRating']),
      runTimeTicks = _int(raw['RunTimeTicks']),
      seriesId = _str(raw['SeriesId']),
      seriesName = _str(raw['SeriesName']),
      seasonId = _str(raw['SeasonId']),
      seasonName = _str(raw['SeasonName']),
      parentId = _str(raw['ParentId']),
      indexNumber = _int(raw['IndexNumber']),
      indexNumberEnd = _int(raw['IndexNumberEnd']),
      parentIndexNumber = _int(raw['ParentIndexNumber']),
      childCount = _int(raw['ChildCount']),
      recursiveItemCount = _int(raw['RecursiveItemCount']),
      isFolder = raw['IsFolder'] == true,
      primaryImageAspectRatio = _dbl(raw['PrimaryImageAspectRatio']),
      imageTags = (raw['ImageTags'] as Map?)?.map((k, v) => MapEntry('$k', '$v')) ?? const {},
      backdropImageTags = (raw['BackdropImageTags'] as List?)?.map((e) => '$e').toList() ?? const [],
      parentBackdropItemId = _str(raw['ParentBackdropItemId']),
      parentBackdropImageTags = (raw['ParentBackdropImageTags'] as List?)?.map((e) => '$e').toList() ?? const [],
      parentLogoItemId = _str(raw['ParentLogoItemId']),
      parentLogoImageTag = _str(raw['ParentLogoImageTag']),
      parentThumbItemId = _str(raw['ParentThumbItemId']),
      parentThumbImageTag = _str(raw['ParentThumbImageTag']),
      seriesPrimaryImageTag = _str(raw['SeriesPrimaryImageTag']),
      genres = (raw['Genres'] as List?)?.map((e) => '$e').toList() ?? const [],
      studios = _list(raw['Studios'], (m) => _str(m['Name']) ?? ''),
      people = _list(raw['People'], Person.new),
      mediaSources = _list(raw['MediaSources'], MediaSource.new),
      chapters = _list(raw['Chapters'], Chapter.new),
      providerIds = (raw['ProviderIds'] as Map?)?.map((k, v) => MapEntry('$k', '$v')) ?? const {},
      userData = raw['UserData'] is Map ? UserData((raw['UserData'] as Map).cast<String, dynamic>()) : null,
      channelNumber = _str(raw['ChannelNumber']),
      currentProgram = raw['CurrentProgram'] is Map ? MediaItem((raw['CurrentProgram'] as Map).cast<String, dynamic>()) : null,
      startDate = _str(raw['StartDate']),
      endDate = _str(raw['EndDate']);

  final Map<String, dynamic> raw;
  final String id, name, type;
  final String? collectionType, overview, premiereDate, dateCreated, officialRating;
  final String? seriesId, seriesName, seasonId, seasonName, parentId, channelNumber, startDate, endDate;
  final String? parentBackdropItemId, parentLogoItemId, parentLogoImageTag, parentThumbItemId, parentThumbImageTag;
  final String? seriesPrimaryImageTag;
  final int? productionYear, runTimeTicks, indexNumber, indexNumberEnd, parentIndexNumber, childCount, recursiveItemCount;
  final double? communityRating, primaryImageAspectRatio;
  final bool isFolder;
  final Map<String, String> imageTags, providerIds;
  final List<String> backdropImageTags, parentBackdropImageTags, genres, studios;
  final List<Person> people;
  final List<MediaSource> mediaSources;
  final List<Chapter> chapters;
  final UserData? userData;
  final MediaItem? currentProgram;

  bool get isMovie => type == 'Movie';
  bool get isSeries => type == 'Series';
  bool get isSeason => type == 'Season';
  bool get isEpisode => type == 'Episode';
  bool get isBoxSet => type == 'BoxSet';
  bool get isPerson => type == 'Person';
  bool get isChannel => type == 'TvChannel';
  bool get isPlayable => isMovie || isEpisode || type == 'Video' || type == 'MusicVideo' || isChannel || type == 'Trailer';

  Duration get runtime => ticksToDuration(runTimeTicks);
  double get progress {
    final p = userData?.playedPercentage;
    if (p != null) return (p / 100).clamp(0, 1);
    final rt = runTimeTicks ?? 0;
    if (rt <= 0) return 0;
    return ((userData?.playbackPositionTicks ?? 0) / rt).clamp(0, 1);
  }

  String get episodeLabel {
    if (!isEpisode) return '';
    final s = parentIndexNumber, e = indexNumber;
    final se = [if (s != null) 'S${s.toString().padLeft(2, '0')}', if (e != null) 'E${e.toString().padLeft(2, '0')}'];
    return se.join('');
  }

  /// Title used on cards: episodes show the series name plus the episode code.
  String get cardTitle => isEpisode && seriesName != null ? seriesName! : name;
  String get cardSubtitle {
    if (isEpisode) return [episodeLabel, name].where((s) => s.isNotEmpty).join(' ');
    if (productionYear != null) return '$productionYear';
    return '';
  }
}

class QueryResult {
  QueryResult(Map<String, dynamic> raw) : items = _list(raw['Items'], MediaItem.new), total = _int(raw['TotalRecordCount']) ?? 0;
  QueryResult.of(this.items) : total = items.length;
  final List<MediaItem> items;
  final int total;
}

class AuthResult {
  AuthResult(Map<String, dynamic> raw)
    : accessToken = _str(raw['AccessToken']) ?? '',
      serverId = _str(raw['ServerId']),
      userId = _str((raw['User'] as Map?)?['Id']) ?? '',
      userName = _str((raw['User'] as Map?)?['Name']) ?? '';
  final String accessToken, userId, userName;
  final String? serverId;
}

class PlaybackInfo {
  PlaybackInfo(Map<String, dynamic> raw) : playSessionId = _str(raw['PlaySessionId']), mediaSources = _list(raw['MediaSources'], MediaSource.new), errorCode = _str(raw['ErrorCode']);
  final String? playSessionId, errorCode;
  final List<MediaSource> mediaSources;
}

class PublicSystemInfo {
  PublicSystemInfo(Map<String, dynamic> raw)
    : serverName = _str(raw['ServerName']) ?? '',
      version = _str(raw['Version']) ?? '',
      id = _str(raw['Id']) ?? '',
      productName = _str(raw['ProductName']) ?? '';
  final String serverName, version, id, productName;
  bool get isJellyfin => productName.toLowerCase().contains('jellyfin');
}
