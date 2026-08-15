# kimia-releases

**⚠️ ملاحظة (2026-08-15): استضافة الملف انتقلت من هذا المستودع إلى Cloudflare R2.** المستودع نفسه لم يعد يُستخدم لتوزيع الملفات — باقٍ فقط كأرشيف/توثيق تاريخي.

## كيفية رفع نسخة جديدة من البرنامج (الطريقة الحالية)

من السيرفر:

```
bash /root/kimia-download-page/publish-release.sh /path/to/installer.exe
```

تحديد الزر المستهدف تلقائي حسب اسم الملف:
- امتداد `.apk` → زر تطبيق قارئ RFID
- الاسم يحتوي كلمة "Lite" (بدون حساسية لحالة الأحرف) → زر النسخة الخفيفة
- أي اسم ثاني → زر النسخة الكاملة

**الاسم يحتوي رقم النسخة** (مثلاً `Setup Kimia Full v26.07.29.0642.exe`) — هذا مقصود، كل نسخة جديدة تحمل اسمها الخاص.

السكربت يسوي 3 أشياء تلقائيًا:
1. يرفع الملف لـ R2 bucket (`kimiaservice`)
2. يحدّث الـ object key بمسار `proxy_pass` المطابق داخل `/etc/nginx/sites-available/kimi`
3. يعمل `nginx -t` ثم `systemctl restart nginx`

ما يحتاج تعديل أي HTML — أزرار التحميل بصفحة `app.html` ثابتة (`/download/full` و `/download/lite`).

## البنية الأمنية الحالية (2026-08-15)

- **الـ R2 bucket خاص تمامًا** — الوصول العام عبر `r2.dev` subdomain **مُعطّل عمدًا**. لا يوجد أي رابط تحميل مباشر يعمل بدون تسجيل دخول.
- كل تحميل يمر عبر nginx على `kimi.nese-sys.cloud`، اللي يتحقق من كوكي جلسة (`kimia_session`) قبل ما يعمل proxy للملف من R2 عبر Cloudflare API (نفس التوكن، `/etc/nginx/snippets/kimi_r2_token.conf`، صلاحية 600 root فقط).
- تسجيل الدخول: صفحة `index.html` (لوحة مخصصة، يوزر/باسورد من `/etc/nginx/.htpasswd_kimi`) → عند النجاح تحصل كوكي جلسة (`HttpOnly`, `Secure`, `SameSite=Strict`, صالحة أسبوع) → تفتح `/app.html` وأزرار `/download/full`، `/download/lite`، `/download/rfid` (تطبيق قارئ RFID، APK).
- Rate limiting مفعّل على `/api/login` (5 محاولات/دقيقة لكل IP) لمنع تخمين كلمة المرور.

## الطريقة القديمة (متروكة، غير مستخدمة حالياً)

كان الملف يُرفع كـ GitHub Release في هذا المستودع باسم ثابت `KimiaSetup.exe` (`/releases/latest/download/KimiaSetup.exe`)، ثم لاحقًا R2 مع وصول عام مباشر عبر `r2.dev`. تم التخلي عن كلا الطريقتين — الوصول العام لملف التثبيت أصبح مُغلق تمامًا، التحميل يمر إجباريًا عبر تسجيل الدخول.
