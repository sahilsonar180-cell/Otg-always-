#!/usr/bin/env bash
# OTG Keeper - generates the whole Android project + GitHub Actions workflow.
# Usage: bash setup.sh   (run inside an empty folder / empty git repo)
# Then: git add . && git commit -m init && git push
# GitHub -> Actions tab -> "Build APK" -> download artifact "otgkeeper-apk".
set -e

mkdir -p app/src/main/java/com/example/otgkeeper .github/workflows

cat > settings.gradle.kts <<'EOF'
pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositories { google(); mavenCentral() }
}
rootProject.name = "OtgKeeper"
include(":app")
EOF

cat > build.gradle.kts <<'EOF'
plugins {
    id("com.android.application") version "8.5.2" apply false
    id("org.jetbrains.kotlin.android") version "1.9.24" apply false
}
EOF

cat > gradle.properties <<'EOF'
org.gradle.jvmargs=-Xmx2g
android.useAndroidX=true
EOF

cat > app/build.gradle.kts <<'EOF'
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.example.otgkeeper"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.example.otgkeeper"
        minSdk = 26
        targetSdk = 28   // Oppo A1k runs Android 9 (API 28)
        versionCode = 1
        versionName = "1.0"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    lint { abortOnError = false }
}
EOF

cat > app/src/main/AndroidManifest.xml <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">

    <uses-permission android:name="android.permission.WRITE_SECURE_SETTINGS"
        tools:ignore="ProtectedPermissions" xmlns:tools="http://schemas.android.com/tools"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
    <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED"/>

    <application
        android:label="OTG Keeper"
        android:allowBackup="false"
        android:theme="@android:style/Theme.Material.Light">

        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN"/>
                <category android:name="android.intent.category.LAUNCHER"/>
            </intent-filter>
        </activity>

        <service android:name=".OtgService" android:exported="false"/>

        <receiver android:name=".BootReceiver" android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.BOOT_COMPLETED"/>
            </intent-filter>
        </receiver>
    </application>
</manifest>
EOF

cat > app/src/main/java/com/example/otgkeeper/OtgService.kt <<'EOF'
package com.example.otgkeeper

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.util.Log

class OtgService : Service() {

    private val handler = Handler(Looper.getMainLooper())

    private val loop = object : Runnable {
        override fun run() {
            enforce()
            handler.postDelayed(this, 15_000)
        }
    }

    private fun enforce() {
        val p = getSharedPreferences("cfg", MODE_PRIVATE)
        val table = p.getString("table", "global") ?: "global"
        val key = p.getString("key", "") ?: ""
        val value = p.getString("value", "1") ?: "1"
        if (key.isBlank()) return
        try {
            val cr = contentResolver
            val cur = when (table) {
                "secure" -> Settings.Secure.getString(cr, key)
                "system" -> Settings.System.getString(cr, key)
                else -> Settings.Global.getString(cr, key)
            }
            if (cur != value) {
                when (table) {
                    "secure" -> Settings.Secure.putString(cr, key, value)
                    "system" -> Settings.System.putString(cr, key, value)
                    else -> Settings.Global.putString(cr, key, value)
                }
                Log.i("OtgKeeper", "set $table/$key=$value (was $cur)")
            }
        } catch (e: Exception) {
            Log.e("OtgKeeper", "failed to write setting", e)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val channelId = "otg"
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(channelId, "OTG Keeper", NotificationManager.IMPORTANCE_LOW)
        )
        val n = Notification.Builder(this, channelId)
            .setContentTitle("OTG Keeper running")
            .setContentText("Keeping OTG enabled")
            .setSmallIcon(android.R.drawable.stat_sys_data_usb)
            .build()
        startForeground(1, n)
        handler.removeCallbacks(loop)
        handler.post(loop)
        return START_STICKY
    }

    override fun onDestroy() {
        handler.removeCallbacks(loop)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
EOF

cat > app/src/main/java/com/example/otgkeeper/BootReceiver.kt <<'EOF'
package com.example.otgkeeper

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val p = context.getSharedPreferences("cfg", Context.MODE_PRIVATE)
        if (p.getBoolean("enabled", false)) {
            context.startForegroundService(Intent(context, OtgService::class.java))
        }
    }
}
EOF

cat > app/src/main/java/com/example/otgkeeper/MainActivity.kt <<'EOF'
package com.example.otgkeeper

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast

class MainActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val p = getSharedPreferences("cfg", MODE_PRIVATE)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(48, 64, 48, 48)
        }

        val status = TextView(this)
        val table = EditText(this).apply {
            hint = "Table: global / secure / system"
            setText(p.getString("table", "global"))
        }
        val key = EditText(this).apply {
            hint = "Setting key (found with adb diff)"
            setText(p.getString("key", ""))
        }
        val value = EditText(this).apply {
            hint = "Value that means ON (usually 1)"
            setText(p.getString("value", "1"))
        }
        val start = Button(this).apply { text = "Save & Start" }
        val stop = Button(this).apply { text = "Stop" }

        fun refresh() {
            val granted = checkSelfPermission(Manifest.permission.WRITE_SECURE_SETTINGS) ==
                PackageManager.PERMISSION_GRANTED
            status.text = if (granted) "WRITE_SECURE_SETTINGS: granted"
            else "WRITE_SECURE_SETTINGS: NOT granted.\nRun on PC:\nadb shell pm grant com.example.otgkeeper android.permission.WRITE_SECURE_SETTINGS"
        }

        start.setOnClickListener {
            p.edit()
                .putString("table", table.text.toString().trim().lowercase())
                .putString("key", key.text.toString().trim())
                .putString("value", value.text.toString().trim())
                .putBoolean("enabled", true)
                .apply()
            startForegroundService(Intent(this, OtgService::class.java))
            Toast.makeText(this, "Started", Toast.LENGTH_SHORT).show()
            refresh()
        }
        stop.setOnClickListener {
            p.edit().putBoolean("enabled", false).apply()
            stopService(Intent(this, OtgService::class.java))
            Toast.makeText(this, "Stopped", Toast.LENGTH_SHORT).show()
        }

        root.addView(status)
        root.addView(table)
        root.addView(key)
        root.addView(value)
        root.addView(start)
        root.addView(stop)
        setContentView(root)
        refresh()
    }
}
EOF

cat > .github/workflows/build.yml <<'EOF'
name: Build APK
on:
  push:
  workflow_dispatch:

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: 17
      - uses: gradle/actions/setup-gradle@v4
        with:
          gradle-version: 8.7
      - run: gradle assembleDebug
      - uses: actions/upload-artifact@v4
        with:
          name: otgkeeper-apk
          path: app/build/outputs/apk/debug/app-debug.apk
EOF

echo "Done. Next: git init (if needed), git add ., git commit, git push to GitHub, then open Actions tab."
