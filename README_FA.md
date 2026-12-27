# Flutify+ (نسخه اندروید `arm64-v8a` و ویندوز `x64`)

این نسخه شخصی‌سازی‌شده از [Flutify](https://github.com/is-hp-is-mad/Flutify) است که **بدون تداخل کنار برنامه اصلی** روی **اندروید** و **ویندوز** نصب می‌شود و با حفظ کامل تم **MD3E** و **Hyper Glass** قابلیت‌ها و بهینه‌سازی‌های زیر را دارد.

[دانلود آخرین Pre-release](https://github.com/mym1383625646/flutify-plus/releases) · [English README](README.md)

---

## ویژگی‌ها و اصلاحات اضافه‌شده

1. **نصب هم‌زمان کنار Flutify اصلی**
   - **اندروید:** شناسه پکیج مستقل (`com.flutify.music.flutify_plus`)، نام برنامه `Flutify+`، کانال نوتیفیکیشن مستقل، `taskAffinity` جداگانه و امضای Release اختصاصی.
   - **ویندوز:** فایل اجرایی مستقل (`FlutifyPlus.exe`)، نام پنجره/AUMID/پروتکل هندلر جداگانه (`Flutify+` / `FlutifyPlus`)، `AppId` نصب‌کننده مستقل و پوشه داده ایزوله (`%APPDATA%\FlutifyPlus\FlutifyPlus`).
2. **کش‌پلی آفلاین (Offline Cache Play)**
   - آهنگ‌هایی که با **Desktop API (PlayPlay v5)** پخش می‌شوند به‌صورت خودکار در `playplay_cache_index.json` ایندکس می‌شوند.
   - هنگام پخش مجدد (حتی بدون اینترنت)، برنامه **قبل از هر درخواست شبکه یا بررسی منطقه** فایل محلی `.ogg` را پخش می‌کند.
   - حذف تک‌آهنگ از کش پخش (دکمه سطل زباله، سوایپ یا منوی `⋮`) یا پاک‌سازی کل کش پخش بدون آسیب به دانلودهای دائمی.
   - حذف لگ آفلاین و تاخیر شروع پخش از طریق کش‌کردن ایندکس در حافظه (بدون I/O دیسک هنگام ساخت UI)، دانلود پیش‌دستانه کاور هنگام ایندکس و دور زدن تاخیرهای Connect/Preload در پخش آفلاین.
3. **دانلود درون‌برنامه‌ای (Downloads & Cache)**
   - پوشه جداگانه `offline_downloads/` که توسط پاک‌سازی خودکار کش (LRU) حذف نمی‌شود.
   - دکمه دانلود در منوی هر آهنگ (`⋮` و منوی نگه داشتن) و دکمه «دانلود همه» در صفحه پلی‌لیست.
   - نمایش وضعیت دانلود (نوار پیشرفت دایره‌ای / تیک سبز دانلودشده) کنار هر آهنگ.
   - صفحه اختصاصی **Downloads & Cache** در بخش **Your Library** (با تب‌های «دانلودشده» و «کش پخش») و مدیریت فضا در **Settings → Storage**.
4. **شافل هوشمند (Smart Shuffle ✨)**
   - دکمه شافل ۳ حالته: `خاموش → شافل عادی → شافل هوشمند ✨`
   - دریافت پیشنهادهای جدید از رادیوی چند آهنگ پلی‌لیست فعلی (`getSongRadio`)، حذف موارد تکراری و قرار دادن در صف پخش با فاصله قابل تنظیم (۲ تا ۵ آهنگ در **Settings → Playback**).
   - نمایش برچسب ✨ در صف پخش (`Queue`) و قابلیت حذف با سوایپ به چپ.
5. **رفع باگ PlayPlay v5 و افزودن به پلی‌لیست**
   - استفاده از `http.Client` تمیز برای احراز هویت DPoP، اصلاح تأیید خودکار OAuth، مسیر جایگزین استریم EME و دکمه یک‌ضرب `Authorize Desktop PlayPlay` در تنظیمات.
   - منوی `⋮` در اندروید الان پلی‌لیست‌های اکانت اسپاتیفای را بلافاصله نمایش می‌دهد و در صورت خطای Pathfinder از مسیر جایگزین `spclient` استفاده می‌کند.
6. **توقف پخش هنگام بستن برنامه (اندروید)**
   - با سوایپ کردن `Flutify+` از لیست برنامه‌های اخیر (Recents)، پخش متوقف می‌شود، زمان فعلی ذخیره می‌شود و نوتیفیکیشن مدیا بسته می‌شود (قابل تنظیم در **Settings → Playback → Stop playback when app is closed**؛ کوچک‌کردن با دکمه Home همچنان در پس‌زمینه پخش را ادامه می‌دهد).
7. **رفع مشکل تغییر اندازه و جابه‌جایی پنجره (ویندوز)**
   - اضافه شدن `WM_NCHITTEST` بومی Win32 (با پشتیبانی DPI) برای ریسایز از لبه‌ها و گوشه‌ها + `DragToResizeArea` جایگزین، آستانه درگ `4px` و فعال شدن `WindowDragArea` در همه صفحات لاگین، تنظیمات و پوسته اصلی.
8. **روانی جابه‌جایی بین صفحات و تب‌ها (اندروید)**
   - حذف `ColorFiltered` تمام‌صفحه (`saveLayer`) در ترنزیشن صفحات و جایگزینی با `RepaintBoundary`، فعال‌سازی ترنزیشن `FadeForwards` در اندروید، گروه‌بندی `BackdropFilter`های نوار پایین زیر `BackdropGroup`، محدود کردن `RawMagnifier` به زمان درگ و ایزوله کردن تب‌های غیرفعال با `TickerMode`.
9. **آپدیتر داخلی اختصاصی Flutify+**
   - اتصال آپدیتر داخلی به مخزن `mym1383625646/flutify-plus` به‌جای مخزن اصلی، پشتیبانی از تگ‌های `plus-pre` / `plus`، شناسایی فایل‌های `FlutifyPlus-*` (شامل نسخه Portable ویندوز) و تأیید خودکار دانلودها با فایل `SHA256SUMS.txt`.
10. **زبان پیش‌فرض انگلیسی**
    - زبان پیش‌فرض برنامه و نام ویجت‌های اندروید روی **انگلیسی (`en`)** تنظیم شده است و چینی و ژاپنی در تنظیمات در دسترس‌اند.

---

## تغییرات فنی و فایل‌های کد

| بخش | فایل‌های کلیدی | خلاصه تغییر |
| --- | --- | --- |
| **هویت مستقل اندروید** | `android/app/build.gradle.kts`, `android/app/src/main/AndroidManifest.xml`, `android/app/src/main/res/values*/strings.xml` | پکیج `com.flutify.music.flutify_plus`، نام `Flutify+`، کانال نوتیفیکیشن و امضای جداگانه |
| **هویت مستقل ویندوز** | `windows/CMakeLists.txt`, `windows/runner/{Runner.rc,main.cpp,media_identity.*,protocol_handler.cpp}`, `windows/installer/flutify.iss`, `tool/package_windows.ps1`, `assets/updates/windows_update.ps1` | فایل اجرایی `FlutifyPlus.exe`، AUMID/پروتکل هندلر/AppId و AppData جداگانه |
| **کش‌پلی آفلاین و دانلودها** | `lib/services/offline/offline_audio_store.dart`, `lib/providers/downloads_provider.dart`, `lib/ui/screens/library/downloads_screen.dart`, `lib/ui/widgets/{track_tile,track_menu,track_options_sheet}.dart`, `lib/services/audio/routed_audio_engine.dart`, `lib/services/audio_player_service.dart`, `lib/app/wiring/connect_wiring.dart` | پوشه `offline_downloads/`، کش حافظه‌ای ایندکس، حذف تک‌آهنگ از کش پخش و پخش فوری آفلاین |
| **شافل هوشمند** | `lib/providers/playback_provider.dart`, `lib/ui/screens/settings/widgets/shortcuts_dialog.dart`, `lib/l10n/app_*.arb` | حالت سه‌گانه شافل، ترکیب پیشنهادهای رادیو با فاصله ۲ تا ۵ آهنگ و برچسب ✨ در صف |
| **PlayPlay v5 و پلی‌لیست‌ها** | `lib/ui/screens/auth/playplay_auth_screen.dart`, `lib/bootstrap/app_bootstrap.dart` | احراز هویت DPoP تمیز، صفحه یک‌ضرب مجوز Desktop و نمایش پلی‌لیست‌های اکانت با مسیر `spclient` |
| **توقف پخش با بستن اپ** | `lib/models/app_preferences.dart`, `lib/app/flutify_app.dart`, `lib/bootstrap/app_bootstrap.dart` | تنظیم `stopPlaybackOnAppClose` (روشن به صورت پیش‌فرض) و توقف تمیز در `onTaskRemoved()` |
| **ریسایز و درگ پنجره ویندوز** | `windows/runner/{snap_layout.h,snap_layout.cpp}`, `lib/ui/shell/desktop/{desktop_window.dart,window_frame.dart}`, `lib/ui/flutify_material_app.dart`, `lib/ui/screens/auth/{login_screen,web_login_screen,playplay_auth_screen,manual_login_screen}.dart` | `WM_NCHITTEST` بومی، `DragToResizeArea` جایگزین و `WindowDragArea` در همه صفحات |
| **روانی ترنزیشن اندروید** | `lib/theme/md3e_theme.dart`, `lib/ui/screens/main_shell.dart`, `lib/ui/shell/mobile/{mobile_bottom_bar.dart,android_floating_bar.dart}` | `FadeForwards`، حذف `saveLayer` تمام‌صفحه، `BackdropGroup` و `TickerMode` برای تب‌ها |
| **آپدیتر داخلی و CI** | `lib/services/updates/update_service.dart`, `lib/models/update_release.dart`, `lib/ui/widgets/update_prompt.dart`, `.github/workflows/build-android-plus.yml`, `test/updates/{update_service_test,update_version_test}.dart` | اتصال به `mym1383625646/flutify-plus`، پشتیبانی `plus-pre`/`FlutifyPlus-*`، تعریف `FLUTIFY_RELEASE_TAG` و تولید `SHA256SUMS.txt` |

---

## دریافت و نصب

با هر Push روی شاخه `main`، گیت‌هاب اکشن به‌صورت خودکار یک **Pre-release عمومی** شامل این فایل‌ها می‌سازد:
- `FlutifyPlus-android-arm64-v8a.apk` (اندروید `arm64-v8a`)
- `FlutifyPlus-windows-x64-setup.exe` (نصب‌کننده ویندوز `x64`)
- `FlutifyPlus-windows-x64-portable.zip` (نسخه پرتابل ویندوز `x64`)
- `SHA256SUMS.txt` (فایل چک‌سام برای تأیید آپدیت داخلی)

> **نکته برای اندروید:** اگر Secretهای امضای ثابت (`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`) در تنظیمات مخزن ست نشده باشند، هر بیلد با کلید موقت جدید امضا می‌شود و برای نصب نسخه جدید روی نسخه قبلی `Flutify+` باید نسخه قبلی را حذف کنید (Flutify اصلی دست‌نخورده می‌ماند).

---

## فعال‌سازی پخش و دانلود آفلاین داخل برنامه
- برای دانلود آفلاین دائم و کش‌پلی `.ogg`، در برنامه وارد حساب شوید و از **Settings → Playback → Use Desktop API (PlayPlay v5) playback** آن را فعال کنید (تأییدیه ریسک اکانت نمایش داده می‌شود).
- **هشدار:** استفاده از پروتکل غیررسمی Desktop API (PlayPlay v5) و خصوصاً دانلود انبوه می‌تواند ریسک محدود شدن اکانت Spotify داشته باشد؛ استفاده با اکانت فرعی پیشنهاد می‌شود.
