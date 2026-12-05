"""Run after `flutter create`: adds the Bluetooth permissions.
Usage: python3 tool/patch_platforms.py android|ios   (from the app folder)
"""
import plistlib
import sys
from pathlib import Path


def android():
    path = Path("android/app/src/main/AndroidManifest.xml")
    text = path.read_text()
    permissions = ""
    if "BLUETOOTH_SCAN" not in text:
        permissions += """
    <uses-permission android:name="android.permission.BLUETOOTH_SCAN" android:usesPermissionFlags="neverForLocation" />
    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
    <uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" android:maxSdkVersion="30" />
"""
    if "android.permission.INTERNET" not in text:
        permissions += """    <uses-permission android:name="android.permission.INTERNET" />
"""
    if not permissions:
        return
    if "<application" not in text:
        sys.exit("AndroidManifest.xml has no <application> tag")
    text = text.replace("<application", permissions + "    <application", 1)
    text = text.replace('android:label="padel_coach"', 'android:label="Padel Wrist"')
    path.write_text(text)


def ios():
    path = Path("ios/Runner/Info.plist")
    with path.open("rb") as f:
        info = plistlib.load(f)
    reason = "Connects to your padel wrist sensor."
    info["NSBluetoothAlwaysUsageDescription"] = reason
    info["NSBluetoothPeripheralUsageDescription"] = reason
    info["CFBundleDisplayName"] = "Padel Wrist"
    info["ITSAppUsesNonExemptEncryption"] = False
    with path.open("wb") as f:
        plistlib.dump(info, f)


if __name__ == "__main__":
    {"android": android, "ios": ios}[sys.argv[1]]()
