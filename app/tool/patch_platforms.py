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
    if "<application" not in text:
        sys.exit("AndroidManifest.xml has no <application> tag")
    if permissions:
        text = text.replace("<application", permissions + "    <application", 1)
    # Android Auto Backup: lets Google restore the saved players and swings after a
    # reinstall or a new phone (when the user has Google backup switched on).
    if "android:allowBackup" not in text:
        text = text.replace("<application", '<application android:allowBackup="true"', 1)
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
    # The Documents folder (where the data lives) is backed up to iCloud by default.
    # These two make it visible in the Files app so it can be copied out by hand.
    info["UIFileSharingEnabled"] = True
    info["LSSupportsOpeningDocumentsInPlace"] = True
    with path.open("wb") as f:
        plistlib.dump(info, f)


if __name__ == "__main__":
    {"android": android, "ios": ios}[sys.argv[1]]()
