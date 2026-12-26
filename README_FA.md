# Flutify+ (نسخه اندروید arm64-v8a)

این نسخه شخصی‌سازی‌شده از [Flutify](https://github.com/is-hp-is-mad/Flutify) است که **بدون تداخل کنار برنامه اصلی** نصب می‌شود و سه قابلیت جدید با حفظ کامل تم **MD3E** و **Hyper Glass** به آن اضافه شده است:

## ویژگی‌های اضافه‌شده
1. **نصب هم‌زمان کنار Flutify اصلی**
   - شناسه پکیج: `com.flutify.music.flutify_plus`
   - نام برنامه: `Flutify+`
   - امضای مستقل اختصاصی (Release Keystore جداگانه در بیلد GitHub Actions)
   - کانال نوتیفیکیشن مستقل (`com.flutify.music.flutify_plus.playback`) و `taskAffinity` جداگانه
2. **کش‌پلی آفلاین (Offline Cache Play)**
   - آهنگ‌هایی که با **Desktop API (PlayPlay v5)** پخش می‌شوند به‌صورت خودکار در `playplay_cache_index.json` ایندکس می‌شوند.
   - هنگام پخش مجدد (حتی بدون اینترنت)، برنامه **قبل از هر درخواست شبکه یا بررسی منطقه** فایل محلی `.ogg` را پخش می‌کند.
3. **دانلود درون‌برنامه‌ای (Downloads & Cache)**
   - پوشه جداگانه `offline_downloads/` که توسط پاک‌سازی خودکار کش (LRU) حذف نمی‌شود.
   - دکمه دانلود در منوی هر آهنگ (`⋮`) و دکمه «دانلود همه» در صفحه پلی‌لیست.
   - نمایش وضعیت دانلود (نوار پیشرفت دایره‌ای / تیک سبز دانلودشده) کنار هر آهنگ.
   - صفحه اختصاصی **آفلاین و دانلود / Downloads & Cache** در بخش **Your Library** (با تب‌های «دانلودشده» و «کش پخش») و مدیریت فضا در **Settings → Storage**.
4. **شافل هوشمند (Smart Shuffle)**
   - دکمه شافل ۳ حالته: `خاموش → شافل عادی → شافل هوشمند ✨`
   - هنگام فعال بودن شافل هوشمند، برنامه از رادیوی چند آهنگِ پلی‌لیست فعلی (`getSongRadio`) پیشنهادهای جدید می‌گیرد، موارد تکراری را حذف می‌کند و آن‌ها را با فاصله قابل تنظیم (۲ تا ۵ آهنگ) در صف پخش قرار می‌دهد.
   - در صف پخش (`Queue`) آهنگ‌های پیشنهادی با آیکون ✨ مشخص می‌شوند و با سوایپ به چپ قابل حذف‌اند.
   - تنظیم فاصله آهنگ‌های پیشنهادی در **Settings → Playback**.

---

## ساخت فایل APK در گیت‌هاب (بدون نیاز به نصب Flutter/Rust/Android SDK)

1. در حساب GitHub خود یک مخزن جدید (مثلاً `flutify-plus` — می‌توانید Private یا Public بگذارید) بسازید.
2. محتویات همین پوشه را روی شاخه `main` آن مخزن آپلود/push کنید:
   - اگر `git` نصب دارید:
     ```bash
     git init -b main
     git add .
     git commit -m "Initial Flutify+ Android mod"
     git remote add origin https://github.com/USERNAME/flutify-plus.git
     git push -u origin main
     ```
   - یا از طریق GitHub Desktop / بارگذاری فایل‌ها روی شاخه `main`.
3. به تب **Actions** در مخزن گیت‌هاب بروید. workflow با نام **`Build Flutify+ Android (arm64-v8a)`** به‌صورت خودکار اجرا می‌شود (و می‌توانید هر زمان به‌صورت دستی هم با `Run workflow` اجرا کنید).
4. پس از اتمام بیلد، فایل **`FlutifyPlus-android-arm64-v8a.apk`** را از بخش **Artifacts** همان اجرا (یا از بخش **Releases → `plus-latest`**) دانلود و روی گوشی اندروید نصب کنید.

> **نکته برای آپدیت‌های بعدی با امضای ثابت:** اگر می‌خواهید نسخه‌های بعدی بدون حذف نسخه قبلی روی هم نصب شوند، می‌توانید یک keystore ثابت بسازید و این ۴ Secret را در تنظیمات مخزن (`Settings → Secrets and variables → Actions`) اضافه کنید:
> - `ANDROID_KEYSTORE_BASE64`
> - `ANDROID_KEYSTORE_PASSWORD`
> - `ANDROID_KEY_ALIAS`
> - `ANDROID_KEY_PASSWORD`
>
> در صورت نبود این Secretها، GitHub Actions به‌صورت خودکار یک keystore اختصاصی برای امضای APK می‌سازد تا بیلد بدون خطا انجام شود.

---

## فعال‌سازی پخش و دانلود آفلاین داخل برنامه
- برای دانلود آفلاین دائم و کش‌پلی `.ogg` بدون DRM، در برنامه وارد حساب شوید و از **Settings → Playback → Use Desktop API (PlayPlay v5) playback** آن را فعال کنید (تأییدیه ریسک اکانت نمایش داده می‌شود).
- **هشدار:** طبق مستندات مخزن اصلی Flutify، استفاده از پروتکل غیررسمی Desktop API (PlayPlay v5) و خصوصاً دانلود انبوه می‌تواند ریسک محدود شدن اکانت Spotify داشته باشد؛ استفاده با اکانت فرعی پیشنهاد می‌شود.
