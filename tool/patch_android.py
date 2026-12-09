"""Integra el widget nativo en el proyecto que genera `flutter create`.

Se ejecuta en GitHub Actions después de `flutter create --platforms=android`.
"""
import pathlib
import re
import shutil

root = pathlib.Path(__file__).resolve().parent.parent
app = root / "android" / "app"
main = app / "src" / "main"

# 1) Código Kotlin y recursos del widget
kt = main / "kotlin" / "com" / "adonis" / "mis_pendientes"
kt.mkdir(parents=True, exist_ok=True)
for f in (root / "native" / "kotlin").glob("*.kt"):
    shutil.copy(f, kt / f.name)
for f in (root / "native" / "res").rglob("*"):
    if f.is_file():
        dest = main / "res" / f.relative_to(root / "native" / "res")
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(f, dest)

# 2) Ícono: cuadro rojo redondeado con palomita blanca
(main / "res" / "mipmap-anydpi-v26").mkdir(parents=True, exist_ok=True)
(main / "res" / "mipmap-anydpi-v26" / "ic_launcher.xml").write_text(
    """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
  <background android:drawable="@color/ic_bg"/>
  <foreground android:drawable="@drawable/ic_fg"/>
</adaptive-icon>
""")
(main / "res" / "values" / "ic_colors.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n<resources><color name="ic_bg">#DC2626</color></resources>\n')
(main / "res" / "drawable" / "ic_fg.xml").write_text(
    """<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">
  <path android:strokeColor="#FFFFFF" android:strokeWidth="8" android:strokeLineCap="round"
      android:strokeLineJoin="round" android:fillColor="#00000000" android:pathData="M37,55l11,11l24,-25"/>
</vector>
""")

# 3) Manifiesto
mf = main / "AndroidManifest.xml"
s = mf.read_text()
if "android.permission.INTERNET" not in s:
    s = s.replace("<application", '<uses-permission android:name="android.permission.INTERNET"/>\n    <application', 1)
if "android.permission.MODIFY_AUDIO_SETTINGS" not in s:
    s = s.replace("<application", '<uses-permission android:name="android.permission.MODIFY_AUDIO_SETTINGS"/>\n    <uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30"/>\n    <application', 1)
if "android.permission.RECORD_AUDIO" not in s:
    s = s.replace("<application", '<uses-permission android:name="android.permission.RECORD_AUDIO"/>\n    <application', 1)
_q = ('<intent><action android:name="android.intent.action.VIEW"/><data android:scheme="https"/></intent>'
      '<intent><action android:name="android.speech.RecognitionService"/></intent>'
      '<intent><action android:name="android.speech.action.RECOGNIZE_SPEECH"/></intent>'
      '<intent><action android:name="android.intent.action.TTS_SERVICE"/></intent>')
if "android.speech.RecognitionService" not in s:
    if "<queries>" in s:
        s = s.replace("<queries>", "<queries>" + _q, 1)
    else:
        s = s.replace("<application", "<queries>" + _q + "</queries>\n    <application", 1)
s = re.sub(r'android:label="[^"]*"', 'android:label="Pendientes"', s, count=1)
block = """
        <receiver android:name=".TodayWidget" android:exported="true" android:label="Pendientes de hoy">
            <intent-filter>
                <action android:name="android.appwidget.action.APPWIDGET_UPDATE"/>
            </intent-filter>
            <meta-data android:name="android.appwidget.provider" android:resource="@xml/today_widget_info"/>
        </receiver>
        <receiver android:name=".WidgetActions" android:exported="false"/>
        <activity android:name=".WidgetClickActivity" android:exported="false"
            android:theme="@android:style/Theme.Translucent.NoTitleBar"
            android:taskAffinity="" android:excludeFromRecents="true" android:noHistory="true"/>
        <service android:name=".TodayWidgetService" android:exported="false"
            android:permission="android.permission.BIND_REMOTEVIEWS"/>
        <receiver android:name="es.antonborri.home_widget.HomeWidgetBackgroundReceiver" android:exported="false">
            <intent-filter>
                <action android:name="es.antonborri.home_widget.action.BACKGROUND"/>
            </intent-filter>
        </receiver>
    </application>"""
if ".TodayWidget" not in s:
    s = s.replace("</application>", block, 1)
mf.write_text(s)

# 4) Gradle: minSdk 24 (home_widget pide 23)
for name in ("build.gradle.kts", "build.gradle"):
    g = app / name
    if g.exists():
        t = g.read_text()
        t = re.sub(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 24", t)
        t = re.sub(r"minSdkVersion\s+flutter\.minSdkVersion", "minSdkVersion 24", t)
        g.write_text(t)

print("Proyecto Android listo con el widget.")
