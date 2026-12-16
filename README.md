<a id="arabic"></a>

<div dir="rtl">

# 🕌 طريق الإسلام — App Islam

تطبيق إسلامي شامل ومجاني مبني بـ **Flutter** يجمع بين **القرآن الكريم**، **مواقيت الصلاة والأذان الأصلي**، **إذاعات وتلاوات القرآن والمرئيات الدعوية**، **المكتبة الحديثية والكتب والفتاوى**، **الأذكار والتسبيح**، **حاسبة المواريث**، وأدوات المتابعة الإيمانية اليومية، بواجهة عصرية وتجربة سلسة تدعم **21 لغة**.

[![Latest Release](https://img.shields.io/github/v/release/hazoza90-hub/App_Islam?label=Release&color=123C33)](https://github.com/hazoza90-hub/App_Islam/releases/latest)
[![Download APK (arm64)](https://img.shields.io/badge/Download-APK%20arm64--v8a-2E7D32?logo=android)](https://github.com/hazoza90-hub/App_Islam/releases/tag/v1.0.0-beee713)
[![Flutter](https://img.shields.io/badge/Flutter-Dart%203.10%2B-02569B?logo=flutter)](https://flutter.dev)
[![Android](https://img.shields.io/badge/Android-SDK%2024%20--%2036-3DDC84?logo=android)](https://developer.android.com)
[![Languages](https://img.shields.io/badge/Languages-21%20Locales-C8A44D)](#languages-ar)

> 🌐 **التنقل السريع / Language:** [🇸🇦 النسخة العربية](#arabic) | [🇺🇸 English Version](#english)

---

## 📥 تحميل التطبيق (APK)

يمكنك تحميل أحدث نسخة بصيغة **APK (`arm64-v8a`)** مباشرة من صفحة الإصدارات:

- 👉 **[تحميل أحدث إصدار من GitHub Releases (`v1.0.0-beee713`)](https://github.com/hazoza90-hub/App_Islam/releases/tag/v1.0.0-beee713)**

---

## ✨ المميزات التفصيلية للتطبيق

### 1. 📖 القرآن الكريم والختمة القرآنية
- **مصحف متكامل لـ 114 سورة**: عرض جميع السور مع معلومات نوع السورة (مكية / مدنية)، عدد الآيات، الجزء، وفلاتر سريعة والبحث الذكي (`quran_search_delegate.dart`).
- **دعم القراءة بالرسم العثماني ورواية ورش**: خط `UthmanicHafs` مع دليل أحكام التجويد لرواية ورش عن نافع (`quran_warsh_nafi_text_pages.v1.json`) وصفحات المصحف المدمجة.
- **تحليل جذور كلمات القرآن** (`QuranRootsScreen`): استكشاف جذور الألفاظ القرآنية ومعانيها وتكرارها.
- **مخطط الختمة اليومية** (`KhatmaScreen`): متابعة ورد التلاوة اليومي وتقدم الختمة بسهولة.

---

### 2. 🕌 مواقيت الصلاة، الأذان الأصلي، نظام Prayer OS والقبلة
- **حساب دقيق لمواقيت الصلاة** (`PrayerTimesScreen`): حساب فلكي عبر حزمة `adhan` وتحديد الموقع التلقائي بـ GPS، مع اختيار طريقة الحساب الفقهية وضبط تنبيهات ما قبل الصلاة.
- **نظام أذان وتنبيهات أصلي على Android (`Native Service`)**:
  - جدولة دقيقة للتنبيهات والأذان والإقامة وتنبيهات الصلاة على النبي ﷺ (`AlarmScheduler`, `AdhanPlaybackService`, `DailyRescheduleReceiver`, `TimeChangeReceiver`).
  - مكتبة مؤذنين متعددة للاختيار (`MuezzinListScreen`, `MuezzinSettingsScreen`, `AdhanPlayerScreen`) مع إمكانية الإيقاف السريع وإعدادات البطارية للأجهزة الحديثة.
- **نظام Prayer OS لمتابعة الالتزام بالصلاة** (`PrayerOSScreen`):
  - تتبع سلاسل الالتزام اليومي (**Streaks**)، نقاط النور والرتب، وخريطة حرارية (**Heatmap**) وحلقات التقدم.
  - شاشات مساعدة: الإحصائيات والتحليلات (`InsightsScreen`)، الإنجازات (`AchievementsScreen`)، المرشد الذكي (`AICoachScreen`)، رحلة الصلاة (`JourneyScreen`)، رفيق العبادة (`BuddyScreen`)، ولوحة المتصدرين (`LeaderboardScreen`).
- **بوصلة القبلة** (`QiblaScreen`): تحديد اتجاه القبلة بدقة باستخدام مستشعرات الهاتف والموقع الجغرافي.

---

### 3. 🎙️ الإذاعات الإسلامية، التلاوات، والسور أونلاين/أوفلاين
- **47 إذاعة إسلامية مباشرة** (`RadioStationsData`): مصنفة حسب الأقسام وتعمل في الخلفية عبر `audio_service` و`audio_session` مع تحكم من شاشة القفل وشريط الإشعارات (`RadioAudioHandler`).
- **تلاوات صوتية ومرئية وخطب مصنفة**: تلاوات لكبار القراء مع مزامنة ذكية للمحتوى وكاش محلي سريع (`RecitationCategoriesData`).
- **محرك بث صوتي ذكي حسب المصدر (`AudioPlayerFactory`)**:
  - ملف ضبط سريع **Fast MP3** (`350ms` لبدء التشغيل) لخوادم MP3 السريعة والإذاعات.
  - ملف ضبط متوازن **Archive Safe** بسقف بافر `3 MB` ومقاوم لتذبذب الاتصال لملفات `archive.org` والصوتيات المضمّنة.
- **مميزات تشغيل متقدمة**:
  - شريط تحكم مصغر عائم على مستوى التطبيق (`GlobalRadioMiniBar`).
  - استئناف تلقائي لموضع الاستماع (`PlaybackPositionService`).
  - مؤقت نوم (Sleep Timer)، سرعات تشغيل متعددة، وقوائم تشغيل (`PlaylistService`).
  - **شريط تقدم ثلاثي الطبقات مثل يوتيوب**: يوضح الجزء المُشغّل + الجزء المُخزّن مؤقتاً (Buffer) + المتبقي.
  - **التحميل للاستماع بدون إنترنت**: تحميل السور والتلاوات وإدارتها من مركز التحميلات (`DownloadsHubScreen`, `DownloadScreen`).
  - **البحث النصي والصوتي** في التلاوات والسور (`RecSearchScreen` + `NativeSpeechPlugin`).

---

### 4. 🎬 مشغل المرئيات المباشرة وقنوات Islam Tube (اليوتيوب الموحّد)
- **مشغل فيديو مباشر مبني على `media_kit` (`libmpv`)** (`SmartVideoController`, `VideoFeedScreen`, `VideoPlayerScreen`):
  - بث تفاعلي قطعة بقطعة بسقف تخزين مؤقت منضبط (`4 MiB` / `12` ثانية)، وتخفيض تلقائي عند الإيقاف المؤقت إلى `5` ثوانٍ لإيقاف استهلاك الإنترنت تماماً، مع إغلاق فوري للاتصال عند الخروج أو التمرير (`VideoCacheManager`).
  - دعم فك التشفير الآمن `hwdec: auto-safe` والتعافي التلقائي من التحذيرات غير الحرجة.
  - **التبديل السلس بالسحب بين الصوت والفيديو** (`AudioVideoSwiper`) مع الحفاظ على موضع التشغيل وتقليل استهلاك البيانات.
  - شريط تقدم ثلاثي الطبقات، نقر مزدوج للتقديم/التأخير `±10` ثوانٍ، سرعات تشغيل (`0.75x` – `2.0x`)، وضع ملء الشاشة، وتحميل الفيديوهات محلياً (`VideoDownloadService`).
- **قسم القنوات (`ChannelsScreen`) ومشغل اليوتيوب العائم الموحّد (`YouTubePlayerSession` & `GlobalYouTubePlayerOverlay`)**:
  - تصفح القنوات الدعوية والمقاطع الطويلة والـ Shorts (`ShortsPlayerScreen`, `ScholarProfileYoutubeScreen`, `ScholarProfileTiktokScreen`).
  - نافذة يوتيوب موحدة تحتفظ بنفس حالة التشغيل **بدون إعادة تحميل من `00:00`** عند الدخول/الخروج من وضع ملء الشاشة.
  - **نافذة مصغرة عائمة قابلة للسحب (Floating PiP)** تتيح لك التصفح في أي قسم داخل التطبيق بينما الفيديو مستمر في التشغيل، مع اختيار الجودة (`Auto` حتى `1080p`) والسرعة وشريط التقدم ثلاثي الطبقات.

---

### 5. 📚 الحديث الشريف، الكتب الإسلامية، والفتاوى
- **موسوعة الحديث الشريف** (`HadithScreen`, `HadithBookScreen`): تضم **8 كتب رئيسية**:
  - صحيح البخاري (7,563 حديثاً) • صحيح مسلم (5,362 حديثاً) • سنن الترمذي (3,956 حديثاً) • سنن النسائي (5,774 حديثاً) • سنن أبي داود (5,274 حديثاً) • سنن ابن ماجه (4,341 حديثاً) • رياض الصالحين (1,896 حديثاً) • الأربعون النووية (42 حديثاً).
- **المكتبة الإسلامية وقارئ الكتب** (`BooksScreen`, `BookVolumesScreen`, `BooksReaderScreen`): تصفح المجلدات والكتب وقراءة ملفات PDF بسلاسة.
- **البحث في الفتاوى والمساعد الذكي** (`FatwaSearchScreen`, `FatwaChatScreen`):
  - بحث محلي فوري ومتقدم بدون إنترنت في آلاف الفتاوى المصنفة (صلاة، زكاة، صيام، حج، طهارة، بيوع، نكاح، عقيدة، أذكار، جنائز) مع فلاتر العلماء والتصنيفات.
  - مساعد محادثة للفتاوى (`UnifiedFatwaAssistant`) للوصول السريع للأحكام والإجابات.

---

### 6. 📿 الأذكار، الأدعية، السنن، والتاريخ والتراث الإسلامي
- **الأذكار والأدعية اليومية** (`AzkarScreen`, `DuaScreen`, `DuaCategoryScreen`): أذكار الصباح والمساء والأدعية الجامعة مصنفة ومزودة ببيانات محلية سريعة.
- **المسبحة الإلكترونية وعداد الحسنات** (`TasbihScreen`, `HasanatScreen`): سبحة تفاعلية متعددة الأذكار وحساب التقدم والأجر.
- **متتبع السنن اليومية وسنن النبي ﷺ** (`SunnahTrackerScreen`, `ProphetSunnahScreen`): متابعة العبادات والسنن النبوية اليومية.
- **أسماء الله الحسنى** (`AsmaAllahScreen`, `AsmaAllahDetailScreen`): استعراض الأسماء الحسنى وشرحها بتصميم تفاعلي مع أداة التكبير الدائرية.
- **عظماء الإسلام** (`GreatMuslimsScreen`, `GreatPersonDetailScreen`): سير وتراجم لشخصيات وعظماء الأمة الإسلامية.
- **إعجاز القرآن والسنة** (`MiraclesScreen`) + بطاقة معجزة يومية في الرئيسية.
- **التقويم الهجري** (`HijriCalendarScreen`): عرض التاريخ الهجري والميلادي والمناسبات الإسلامية.
- **حاسبة المواريث الشرعية** (`InheritanceScreen`): حساب وتوزيع الأنصبة الشرعية للمواريث بدقة.

---

### 7. 🎨 التخصيص، الحساب الشخصي، والبحث الشامل
- **واجهة قابلة للتخصيص بالكامل**: الوضع الداكن والفاتح، ألوان متعددة للثيم، وإعادة ترتيب وإخفاء/إظهار بطاقات الشاشة الرئيسية (`HomeReorderSheet`).
- **البحث الشامل** (`GlobalSearchDelegateScreen`): بحث سريع عبر أقسام التطبيق المختلفة.
- **الحساب والمزامنة السحابية** (`AuthScreen`, `ProfileScreen`): تسجيل الدخول بالبريد الإلكتروني / التحقق عبر OTP / Google Sign-In أو التصفح كضيف مع حفظ الإحصائيات السحابية عبر Firebase.

---

<a id="languages-ar"></a>

## 🌍 اللغات المدعومة

يدعم التطبيق **21 لغة** مع دعم كامل لاتجاه النص (RTL / LTR):

`العربية (ar)` • `English (en)` • `Français (fr)` • `Deutsch (de)` • `Español (es)` • `Italiano (it)` • `Português (pt)` • `Nederlands (nl)` • `Русский (ru)` • `Türkçe (tr)` • `اردو (ur)` • `Bahasa Indonesia (id)` • `Bahasa Melayu (ms)` • `हिन्दी (hi)` • `日本語 (ja)` • `中文 (zh)` • `Oʻzbekcha (uz)` • `Kiswahili (sw)` • `Hausa (ha)` • `አማርኛ (am)` • `Soomaali (so)`

---

## 🛠️ التقنيات المستخدمة (Tech Stack)

| المجال | التقنية / الحزمة |
| :--- | :--- |
| **إطار العمل** | Flutter & Dart (`sdk: ^3.10.1`) |
| **إدارة الحالة** | `provider` |
| **الصوت والإذاعات** | `just_audio`, `audio_service`, `audio_session` |
| **الفيديو المباشر** | `media_kit`, `media_kit_video`, `media_kit_libs_android_video` (`libmpv`, دعم صفحات 16KB لأندرويد 16) |
| **مشغل اليوتيوب** | `webview_flutter`, `webview_flutter_android`, `youtube_player_flutter` |
| **الصور والكاش** | `cached_network_image`, `flutter_cache_manager`, `sqflite`, `shared_preferences` |
| **مواقيت الصلاة والقبلة** | `adhan`, `geolocator`, `geocoding`, `flutter_compass`, `sensors_plus`, `hijri` |
| **الإشعارات والنظام الأصلي** | Android Kotlin (`AlarmScheduler`, `AdhanPlaybackService`, `NativeSpeechPlugin`), `flutter_local_notifications` |
| **الخدمات السحابية** | `firebase_core`, `firebase_auth`, `cloud_firestore`, `google_sign_in` |
| **أدوات أخرى** | `flutter_pdfview`, `speech_to_text`, `dio`, `http`, `share_plus`, `url_launcher`, `wakelock_plus` |

---

## 🚀 التشغيل والبناء محلياً

```bash
# 1. استنساخ المشروع
git clone https://github.com/hazoza90-hub/App_Islam.git
cd App_Islam

# 2. تثبيت الحزم
flutter pub get

# 3. التحقق من الكود والاختبارات
flutter analyze
flutter test

# 4. بناء نسخة Release APK لمعمارية arm64-v8a
flutter build apk --release --target-platform android-arm64
```

</div>

---

<a id="english"></a>

# App Islam — Islamic Companion App

A comprehensive, feature-rich Islamic mobile application built with **Flutter**, bringing together the **Holy Quran**, **Astronomical Prayer Times & Native Android Adhan**, **Live Islamic Radios, Recitations & Direct Video Streaming**, **Hadith & Islamic Library**, **Offline Fatwa Search & Assistant**, **Adhkar & Digital Tasbih**, **Islamic Inheritance Calculator**, and **21-language localization**.

[![Latest Release](https://img.shields.io/github/v/release/hazoza90-hub/App_Islam?label=Release&color=123C33)](https://github.com/hazoza90-hub/App_Islam/releases/latest)
[![Download APK (arm64)](https://img.shields.io/badge/Download-APK%20arm64--v8a-2E7D32?logo=android)](https://github.com/hazoza90-hub/App_Islam/releases/tag/v1.0.0-beee713)
[![Flutter](https://img.shields.io/badge/Flutter-Dart%203.10%2B-02569B?logo=flutter)](https://flutter.dev)
[![Android](https://img.shields.io/badge/Android-SDK%2024%20--%2036-3DDC84?logo=android)](https://developer.android.com)
[![Languages](https://img.shields.io/badge/Languages-21%20Locales-C8A44D)](#supported-languages)

---

## 📥 Download (APK)

Download the pre-built **Android `arm64-v8a` Release APK** directly from GitHub Releases:

- 👉 **[Download Latest Release (`v1.0.0-beee713`)](https://github.com/hazoza90-hub/App_Islam/releases/tag/v1.0.0-beee713)**

---

## ✨ Detailed Features

### 1. 📖 Holy Quran & Khatma Planner
- **All 114 Surahs (`QuranScreen`)**: Browse with Makki/Madani filtering, verse counts, Juz references, and instant Quran search (`quran_search_delegate.dart`).
- **Uthmani Script & Warsh 'an Nafi' Support**: Includes `UthmanicHafs` typography, Warsh Tajweed legend & audited Warsh text (`quran_warsh_nafi_text_pages.v1.json`), and bundled Mushaf page assets.
- **Quranic Roots Explorer (`QuranRootsScreen`)**: Explore Arabic triliteral/quadriliteral Quranic word roots.
- **Khatma Tracker (`KhatmaScreen`)**: Plan and track your daily Quran reading and completion progress.

---

### 2. 🕌 Prayer Times, Native Android Adhan, Prayer OS & Qibla
- **Astronomical Prayer Times (`PrayerTimesScreen`)**: Powered by `adhan` + GPS geolocation (`geolocator` / `geocoding`), configurable calculation methods, pre-prayer reminders, and a live countdown card on Home.
- **Native Android Adhan & Alarm Engine (`Kotlin`)**:
  - Exact alarm scheduling (`AlarmScheduler`, `DailyRescheduleReceiver`, `TimeChangeReceiver`) and dedicated foreground playback service (`AdhanPlaybackService`) for Adhan, Iqama, prayer reminders, and Salawat reminders.
  - Multiple selectable Muezzins (`MuezzinListScreen`, `MuezzinSettingsScreen`, `AdhanPlayerScreen`) with bundled audio & visual assets.
- **Prayer OS (`PrayerOSScreen`)**:
  - Habit-building dashboard featuring prayer streaks, Noor points & ranks, activity heatmaps, progress rings, `InsightsScreen`, `AchievementsScreen`, `AICoachScreen`, `JourneyScreen`, `BuddyScreen`, and `LeaderboardScreen`.
- **Qibla Compass (`QiblaScreen`)**: Real-time compass bearing calculated from device magnetometer/sensors and user location.

---

### 3. 🎙️ Islamic Radio, Recitations & Online/Offline Surah Player
- **47 Live Islamic Radio Stations (`RadioStationsData`)**: Categorized live streams with background playback (`audio_service`, `audio_session`) and lock-screen media notifications (`RadioAudioHandler`).
- **Curated Recitations & Audio Lectures**: Synced and locally cached categories (`RecitationCategoriesData`).
- **Smart Per-Source Audio Buffering (`AudioPlayerFactory`)**:
  - **`fastMp3` profile**: Sub-second startup (`350ms` playback threshold) for live radio and fast MP3 CDNs.
  - **`archiveSafe` profile**: Dedicated `3 MB` buffer cap tuned for `archive.org` and `.mp4`/`.m4v`/`.mkv`/`.webm` audio streams.
- **Rich Playback Controls**:
  - App-wide mini player overlay (`GlobalRadioMiniBar`), automatic playback position resume (`PlaybackPositionService`), sleep timer, speed control, playlist queue (`PlaylistService`), and **YouTube-style 3-layer buffered progress bars** (`Slider.secondaryTrackValue`).
  - Offline downloads hub (`DownloadsHubScreen`) and voice/text search (`RecSearchScreen` + `NativeSpeechPlugin`).

---

### 4. 🎬 Direct Video (`media_kit`) & Unified Floating YouTube Player
- **Direct Video Streaming on `media_kit` (`libmpv`)** (`SmartVideoController`, `VideoCacheManager`, `VideoFeedScreen`, `VideoPlayerScreen`):
  - Piece-by-piece bounded streaming buffer (`4 MiB` demuxer cap / `12s` readahead, dropping to a `5s` buffer cushion when paused, and instant socket teardown on `dispose()`).
  - `hwdec: auto-safe` hardware/software decoding fallback and non-fatal warning filtering for reliable playback across archive servers.
  - Seamless **Audio ↔ Video Swipe** (`AudioVideoSwiper`), double-tap `±10s` seek, `0.75x`–`2.0x` playback speeds, fullscreen landscape toggle, 3-layer buffered progress bar, and offline video downloads (`VideoDownloadService`).
- **Channels / Islam Tube & Persistent Floating YouTube Overlay (`YouTubePlayerSession` & `GlobalYouTubePlayerOverlay`)**:
  - Curated Islamic channels, scholar profiles (`ScholarProfileYoutubeScreen`, `ScholarProfileTiktokScreen`), and vertical shorts (`ShortsPlayerScreen`).
  - Persistent `WebViewWidget` architecture delivering **zero-reload** fullscreen transitions, quality switching (`Auto` up to `1080p`), speed controls, 3-layer buffer bar, and a draggable **Floating PiP Mini-Window** while browsing the rest of the app.

---

### 5. 📚 Hadith Library, Islamic Books & Offline Fatwa Engine
- **Hadith Collections (`HadithScreen`, `HadithBookScreen`)**: **8 major books**:
  - Sahih al-Bukhari (7,563) • Sahih Muslim (5,362) • Jami' at-Tirmidhi (3,956) • Sunan an-Nasa'i (5,774) • Sunan Abi Dawud (5,274) • Sunan Ibn Majah (4,341) • Riyad as-Salihin (1,896) • An-Nawawi's 40 Hadith (42).
- **Islamic Library (`BooksScreen`, `BookVolumesScreen`, `BooksReaderScreen`)**: Multi-volume books and integrated PDF viewer (`flutter_pdfview`).
- **Fatwa Search & Assistant (`FatwaSearchScreen`, `FatwaChatScreen`)**:
  - Fast offline local & advanced search categorized by topic (Prayer, Zakat, Fasting, Hajj, Purity, Trade, Marriage, Creed, Adhkar, Funerals) with scholar filters.
  - Interactive Fatwa chat assistant (`UnifiedFatwaAssistant`).

---

### 6. 📿 Adhkar, Duas, Sunnah, History & Islamic Tools
- **Adhkar & Duas (`AzkarScreen`, `DuaScreen`)**: Comprehensive categorized daily supplications stored locally offline.
- **Digital Tasbih & Hasanat Counter (`TasbihScreen`, `HasanatScreen`)**: Interactive dhikr beads and reward tracking.
- **Sunnah Tracker & Prophet's Sunnah (`SunnahTrackerScreen`, `ProphetSunnahScreen`)**: Daily Sunnah habit tracker and Prophetic Sunnah guide.
- **99 Names of Allah (`AsmaAllahScreen`, `AsmaAllahDetailScreen`)**: Interactive names explorer with detailed meanings.
- **Great Muslims (`GreatMuslimsScreen`, `GreatPersonDetailScreen`)**: Biographies of prominent Islamic scholars and historical figures.
- **Miracles (`MiraclesScreen`) & Hijri Calendar (`HijriCalendarScreen`)**: Daily scientific/Quranic miracles and Hijri-Gregorian calendar.
- **Islamic Inheritance Calculator (`InheritanceScreen`)**: Rule-based Mirath share distribution calculator.

---

### 7. 🎨 Customization, Accounts & Global Search
- **Customizable Home (`HomeReorderSheet`)**: Drag-and-drop card reordering, visibility toggles, Light/Dark themes, and customizable accent palettes.
- **Global Search (`GlobalSearchDelegateScreen`)**: Unified search across app modules.
- **Authentication & Sync (`AuthScreen`, `ProfileScreen`)**: Email/OTP verification, Google Sign-In, Guest mode, and Firestore stats syncing (`StatsService`).

---

## Supported Languages

Full **21-locale** localization with automatic RTL/LTR layout support:

`العربية (ar)` • `English (en)` • `Français (fr)` • `Deutsch (de)` • `Español (es)` • `Italiano (it)` • `Português (pt)` • `Nederlands (nl)` • `Русский (ru)` • `Türkçe (tr)` • `اردو (ur)` • `Bahasa Indonesia (id)` • `Bahasa Melayu (ms)` • `हिन्दी (hi)` • `日本語 (ja)` • `中文 (zh)` • `Oʻzbekcha (uz)` • `Kiswahili (sw)` • `Hausa (ha)` • `አማርኛ (am)` • `Soomaali (so)`

---

## 🛠️ Tech Stack

| Layer | Technologies |
| :--- | :--- |
| **Framework** | Flutter & Dart (`sdk: ^3.10.1`) |
| **State Management** | `provider` |
| **Audio & Radio** | `just_audio`, `audio_service`, `audio_session` |
| **Direct Video** | `media_kit`, `media_kit_video`, `media_kit_libs_android_video` (`libmpv`, Android 16KB page-size compatible) |
| **YouTube Playback** | `webview_flutter`, `webview_flutter_android`, `youtube_player_flutter` |
| **Caching & Storage** | `cached_network_image`, `flutter_cache_manager`, `sqflite`, `shared_preferences` |
| **Prayer & Qibla** | `adhan`, `geolocator`, `geocoding`, `flutter_compass`, `sensors_plus`, `hijri` |
| **Native Android** | Kotlin (`AlarmScheduler`, `AdhanPlaybackService`, `NativeSpeechPlugin`), `flutter_local_notifications` |
| **Auth & Cloud** | `firebase_core`, `firebase_auth`, `cloud_firestore`, `google_sign_in` |
| **Utilities** | `flutter_pdfview`, `speech_to_text`, `dio`, `http`, `share_plus`, `url_launcher`, `wakelock_plus` |

---

## 🚀 Getting Started

```bash
# 1. Clone the repository
git clone https://github.com/hazoza90-hub/App_Islam.git
cd App_Islam

# 2. Install dependencies
flutter pub get

# 3. Run static analysis & tests
flutter analyze
flutter test

# 4. Build arm64-v8a release APK
flutter build apk --release --target-platform android-arm64
```
