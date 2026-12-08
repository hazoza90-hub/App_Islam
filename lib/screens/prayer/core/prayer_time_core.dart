import 'package:adhan/adhan.dart';
import 'package:intl/intl.dart';
import 'package:timezone/timezone.dart' as tz;

/// القواعد المشتركة لكل أجزاء مواقيت الصلاة.
class PrayerMethodCatalog {
  static const String automaticKey = 'auto';
  static const String madhabPrefKey = 'prayer_madhab';

  static Madhab parseMadhab(String? key) =>
      key == 'hanafi' ? Madhab.hanafi : Madhab.shafi;

  static int apiSchool(String? key) => key == 'hanafi' ? 1 : 0;

  static const Map<String, int> apiIds = {
    'karachi': 1,
    'isna': 2,
    'mwl': 3,
    'umm_al_qura': 4,
    'egyptian': 5,
    'tehran': 7,
    'gulf': 8,
    'kuwait': 9,
    'qatar': 10,
    'singapore': 11,
    'france': 12,
    'turkey': 13,
    'russia': 14,
    'moonsighting': 15,
    'dubai': 16,
    'jakim': 17,
    'tunisia': 18,
    'algeria': 19,
    'kemenag': 20,
    'morocco': 21,
    'portugal': 22,
    'jordan': 23,
  };

  static int apiId(String key) => apiIds[key] ?? apiIds['mwl']!;

  static String displayName(String key) {
    return switch (key) {
      automaticKey => 'تلقائي حسب الموقع',
      'karachi' => 'جامعة العلوم الإسلامية - كراتشي',
      'isna' => 'الجمعية الإسلامية لأمريكا الشمالية (ISNA)',
      'mwl' => 'رابطة العالم الإسلامي (MWL)',
      'umm_al_qura' => 'أم القرى',
      'egyptian' => 'الهيئة المصرية العامة للمساحة',
      'tehran' => 'جامعة طهران',
      'gulf' => 'تقويم الخليج',
      'kuwait' => 'الكويت',
      'qatar' => 'قطر',
      'singapore' => 'سنغافورة',
      'france' => 'اتحاد المنظمات الإسلامية في فرنسا',
      'turkey' => 'تركيا',
      'russia' => 'روسيا',
      'moonsighting' => 'لجنة رؤية الهلال',
      'dubai' => 'دبي',
      'jakim' => 'جاكيم - ماليزيا',
      'tunisia' => 'تونس',
      'algeria' => 'الجزائر',
      'kemenag' => 'وزارة الشؤون الدينية - إندونيسيا',
      'morocco' => 'المغرب',
      'portugal' => 'البرتغال',
      'jordan' => 'الأردن',
      _ => 'رابطة العالم الإسلامي (MWL)',
    };
  }

  static String explanation(String key) {
    return switch (key) {
      automaticKey =>
        'يختار التطبيق الطريقة الأقرب للبلد من إحداثيات موقعك، ويتحدث الاختيار عند انتقالك إلى بلد آخر.',
      'egyptian' => 'مناسبة لمصر؛ الاختلاف الأساسي يظهر عادة في الفجر والعشاء.',
      'umm_al_qura' => 'مناسبة غالبًا للسعودية؛ تعتمد تقويم أم القرى.',
      'mwl' => 'طريقة عالمية شائعة، ويمكن استخدامها عند عدم توفر طريقة محلية.',
      _ =>
        'تؤثر الطريقة أساسًا في الفجر والعشاء، بينما تبقى الظهر والعصر والمغرب متقاربة غالبًا.',
    };
  }

  /// Chooses the most appropriate published calculation convention for the
  /// saved coordinates. More specific regions must stay above broad regions.
  static String autoForLocation(double latitude, double longitude) {
    final lat = latitude;
    final lng = longitude;

    // Palestine & Jordan (separated from northern Saudi Arabia and southern Syria)
    final inPalestine =
        lat >= 31.2 && lat <= 33.25 && lng >= 34.2 && lng <= 35.6;
    final jordanSouthEastBound =
        lat < 31.0 ? 35.6 + (lat - 29.5) * 0.85 : 36.9;
    final inJordanWestCentral =
        lat >= 29.5 &&
        lat <= 32.58 &&
        lng >= 34.95 &&
        lng <= jordanSouthEastBound;
    final inJordanNorthEastCorridor =
        lat >= 32.0 && lat <= 32.65 && lng >= 36.9 && lng <= 38.8;
    if (inPalestine || inJordanWestCentral || inJordanNorthEastCorridor) {
      return 'jordan';
    }

    // Specific Gulf countries (must appear before broad umm_al_qura box)
    if (lat >= 28.4 && lat <= 30.2 && lng >= 46.4 && lng <= 48.6) {
      return 'kuwait';
    }
    final inBahrain =
        lat >= 25.5 && lat <= 26.4 && lng >= 50.3 && lng <= 50.8;
    if (inBahrain) {
      return 'gulf';
    }
    if (lat >= 24.3 && lat <= 26.3 && lng >= 50.75 && lng <= 51.8) {
      return 'qatar';
    }
    if (lat >= 22.4 && lat <= 26.5 && lng >= 51.4 && lng <= 56.5) {
      return 'dubai';
    }
    final omanWestBound = lat < 20.0 ? 53.1 : 55.5;
    final inOman =
        lat >= 16.6 && lat <= 26.5 && lng >= omanWestBound && lng <= 60.0;
    if (inOman) {
      return 'gulf';
    }

    // Egypt with Red-Sea-aware eastern boundary so NW Saudi coast isn't swallowed
    final egyptEastBound = lat >= 27.5 ? 34.9 : 34.9 + (27.5 - lat) * 0.35;
    if (lat >= 22.0 && lat <= 31.8 && lng >= 24.5 && lng <= egyptEastBound) {
      return 'egyptian';
    }

    // Saudi Arabia & Yemen
    if (lat >= 16.0 && lat <= 32.3 && lng >= 34.5 && lng <= 55.8) {
      return 'umm_al_qura';
    }

    // Morocco (eastern boundary tracks border with western Algeria: Tlemcen/Bechar/Tindouf)
    final double moroccoEastBound;
    if (lat >= 32.5) {
      moroccoEastBound = -1.7;
    } else if (lat >= 30.0) {
      moroccoEastBound = -2.8 - (32.5 - lat) * 0.9;
    } else if (lat >= 27.6) {
      moroccoEastBound = -5.0 - (30.0 - lat) * 1.55;
    } else {
      moroccoEastBound = -8.67;
    }
    if (lat >= 20.8 &&
        lat <= 36.0 &&
        lng >= -17.1 &&
        lng <= moroccoEastBound) {
      return 'morocco';
    }

    // Tunisia (separated from eastern Algeria: Annaba/Souk Ahras/Tebessa)
    final tunisiaWestBound = lat >= 34.0 ? 8.35 : 7.6;
    if (lat >= 30.2 && lat <= 37.6 && lng >= tunisiaWestBound && lng <= 11.6) {
      return 'tunisia';
    }

    if (lat >= 19.0 && lat <= 37.2 && lng >= -8.7 && lng <= 12.0) {
      return 'algeria';
    }

    if (lat >= 24.0 && lat <= 40.5 && lng >= 44.0 && lng <= 63.5) {
      return 'tehran';
    }
    if (lat >= 35.5 && lat <= 42.5 && lng >= 25.5 && lng <= 45.0) {
      return 'turkey';
    }
    if (lat >= 5.0 && lat <= 37.5 && lng >= 60.0 && lng <= 97.5) {
      return 'karachi';
    }
    if (lat >= 1.1 && lat <= 1.6 && lng >= 103.5 && lng <= 104.1) {
      return 'singapore';
    }
    if (lat >= 0.8 && lat <= 7.5 && lng >= 99.0 && lng <= 120.0) {
      return 'jakim';
    }
    if (lat >= -11.5 && lat <= 6.5 && lng >= 94.0 && lng <= 141.5) {
      return 'kemenag';
    }
    if (lat >= 41.0 && lat <= 51.5 && lng >= -5.5 && lng <= 10.0) {
      return 'france';
    }
    if (lat >= 36.5 && lat <= 42.5 && lng >= -10.0 && lng <= -6.0) {
      return 'portugal';
    }
    if (lat >= 41.0 && lat <= 72.0 && lng >= 27.0 && lng <= 180.0) {
      return 'russia';
    }
    if (lat >= 7.0 && lat <= 84.0 && lng >= -170.0 && lng <= -52.0) {
      return 'isna';
    }
    if (lat >= 18.0 && lat <= 37.5 && lng >= -18.0 && lng <= 37.5) {
      return 'egyptian';
    }
    return 'mwl';
  }

  static HighLatitudeRule recommendedHighLatitudeRule(Coordinates coordinates) {
    return coordinates.latitude.abs() > 48.0
        ? HighLatitudeRule.seventh_of_the_night
        : HighLatitudeRule.middle_of_the_night;
  }

  static CalculationParameters parameters(
    String key, {
    Madhab madhab = Madhab.shafi,
    Coordinates? coordinates,
  }) {
    final parameters = switch (key) {
      'karachi' => CalculationMethod.karachi.getParameters(),
      'isna' => CalculationMethod.north_america.getParameters(),
      'umm_al_qura' => CalculationMethod.umm_al_qura.getParameters(),
      'egyptian' => CalculationMethod.egyptian.getParameters(),
      'tehran' => CalculationMethod.tehran.getParameters(),
      'kuwait' => CalculationMethod.kuwait.getParameters(),
      'qatar' => CalculationMethod.qatar.getParameters(),
      'singapore' => CalculationMethod.singapore.getParameters(),
      'jakim' => CalculationParameters(fajrAngle: 20.0, ishaAngle: 18.0),
      'kemenag' => CalculationParameters(fajrAngle: 20.0, ishaAngle: 18.0),
      'turkey' => CalculationMethod.turkey.getParameters(),
      'moonsighting' =>
        CalculationMethod.moon_sighting_committee.getParameters(),
      'dubai' => CalculationMethod.dubai.getParameters(),
      'gulf' => CalculationParameters(fajrAngle: 19.5, ishaInterval: 90),
      'algeria' => CalculationParameters(fajrAngle: 18.0, ishaAngle: 17.0),
      'tunisia' => CalculationParameters(fajrAngle: 18.0, ishaAngle: 18.0),
      'morocco' => CalculationParameters(fajrAngle: 19.0, ishaAngle: 17.0),
      'jordan' => CalculationParameters(
        fajrAngle: 18.0,
        ishaAngle: 18.0,
      ).withMethodAdjustments(PrayerAdjustments(maghrib: 5)),
      'france' => CalculationParameters(fajrAngle: 12.0, ishaAngle: 12.0),
      'russia' => CalculationParameters(fajrAngle: 16.0, ishaAngle: 15.0),
      'portugal' => CalculationParameters(
        fajrAngle: 18.0,
        ishaInterval: 77,
      ).withMethodAdjustments(PrayerAdjustments(maghrib: 3)),
      _ => CalculationMethod.muslim_world_league.getParameters(),
    };
    parameters.madhab = madhab;
    if (coordinates != null) {
      parameters.highLatitudeRule = recommendedHighLatitudeRule(coordinates);
    }
    return parameters;
  }

  static Map<String, String> calculateDay({
    required double latitude,
    required double longitude,
    required DateTime day,
    required String method,
    String? timeZoneId,
    Madhab madhab = Madhab.shafi,
  }) {
    final coordinates = Coordinates(latitude, longitude);
    final calculated = PrayerTimes.utc(
      coordinates,
      DateComponents(day.year, day.month, day.day),
      parameters(method, madhab: madhab, coordinates: coordinates),
    );
    final location = PrayerClock.tryLocation(timeZoneId);
    final fmt = DateFormat('HH:mm');
    String formatInstant(DateTime utcTime) {
      final zoned =
          location == null
              ? utcTime.toLocal()
              : tz.TZDateTime.from(utcTime, location);
      return fmt.format(zoned);
    }

    return {
      'Fajr': formatInstant(calculated.fajr),
      'Sunrise': formatInstant(calculated.sunrise),
      'Dhuhr': formatInstant(calculated.dhuhr),
      'Asr': formatInstant(calculated.asr),
      'Maghrib': formatInstant(calculated.maghrib),
      'Isha': formatInstant(calculated.isha),
    };
  }
}

class PrayerClock {
  static String toAladhanDate(String isoDate) {
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(isoDate);
    if (match == null) return isoDate;
    return '${match.group(3)}-${match.group(2)}-${match.group(1)}';
  }

  static String fromAladhanDate(String apiDate) {
    final match = RegExp(r'^(\d{2})-(\d{2})-(\d{4})$').firstMatch(apiDate);
    if (match == null) return apiDate;
    return '${match.group(3)}-${match.group(2)}-${match.group(1)}';
  }

  static tz.Location? tryLocation(String? timeZoneId) {
    final id = timeZoneId?.trim();
    if (id == null || id.isEmpty) return null;
    try {
      return tz.getLocation(id);
    } catch (_) {
      return null;
    }
  }

  static DateTime nowAt(String? timeZoneId, {DateTime? now}) {
    final instant = now ?? DateTime.now();
    final location = tryLocation(timeZoneId);
    return location == null ? instant : tz.TZDateTime.from(instant, location);
  }

  static String dateKey(DateTime instant, String? timeZoneId) {
    return DateFormat('yyyy-MM-dd').format(nowAt(timeZoneId, now: instant));
  }

  static DateTime wallTime({
    required DateTime date,
    required String time,
    String? timeZoneId,
  }) {
    final parts = cleanTime(time).split(':');
    final hour = int.tryParse(parts.elementAtOrNull(0) ?? '') ?? 0;
    final minute = int.tryParse(parts.elementAtOrNull(1) ?? '') ?? 0;
    final location = tryLocation(timeZoneId);
    if (location == null) {
      return DateTime(date.year, date.month, date.day, hour, minute);
    }
    return tz.TZDateTime(
      location,
      date.year,
      date.month,
      date.day,
      hour,
      minute,
    );
  }

  static DateTime nextDayWallTime({
    required DateTime date,
    required String time,
    String? timeZoneId,
  }) {
    final location = tryLocation(timeZoneId);
    if (location == null) {
      final tomorrow = DateTime(date.year, date.month, date.day + 1);
      return wallTime(date: tomorrow, time: time);
    }
    final localDate = tz.TZDateTime(
      location,
      date.year,
      date.month,
      date.day + 1,
    );
    return wallTime(date: localDate, time: time, timeZoneId: timeZoneId);
  }

  static int offsetMinutes(DateTime date, String? timeZoneId) {
    final location = tryLocation(timeZoneId);
    final local = location == null ? date : tz.TZDateTime.from(date, location);
    return local.timeZoneOffset.inMinutes;
  }

  static String cleanTime(String value) {
    final match = RegExp(r'\b([01]?\d|2[0-3]):([0-5]\d)\b').firstMatch(value);
    if (match == null) return '00:00';
    return '${match.group(1)!.padLeft(2, '0')}:${match.group(2)}';
  }
}

extension _SafeListRead<T> on List<T> {
  T? elementAtOrNull(int index) =>
      index >= 0 && index < length ? this[index] : null;
}
