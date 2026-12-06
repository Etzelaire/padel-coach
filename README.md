PADEL WRIST - SETUP GUIDE

STATUS
Nothing here has been compiled with the real Arduino or Flutter tools, or run on
hardware. Expect to fix some errors on the first build. Copy the full error log
back to Claude.

CONTENTS
firmware/padel_wrist/padel_wrist.ino   code for the M5StickS3
app/                                   phone app (Flutter)
codemagic.yaml                         build instructions for Codemagic

1. FLASH THE STICK (Windows)
  a. Install Arduino IDE 2.
  b. Add M5Stack board support (follow the M5StickS3 page on docs.m5stack.com).
  c. Library Manager: install M5Unified.
  d. Open padel_wrist.ino, select board M5StickS3 and its port, press Upload.
  e. Plug the IMU unit into the stick with the Grove cable.

2. BUILD THE APP
  a. Put the CONTENTS of this folder in a Git repository (for example a private
     GitHub repository). codemagic.yaml must be at the top level.
  b. In Codemagic add the repository and choose the codemagic.yaml setup.

  Android: run "Android APK", download app-release.apk, open it on the phone and
  allow installing from that source. Test builds are signed with temporary debug
  keys: a newer build may require uninstalling the old one, which ERASES saved
  players and swings. Export your data first. Ask for a permanent signing key
  before real students use it.

  iPhone: needs a paid Apple Developer Program membership.
    - Register bundle ID com.padelcoach.padelCoach and create the app in
      App Store Connect.
    - In Codemagic add an App Store Connect API key named padel_asc_key.
    - In Codemagic code signing identities, add a distribution certificate and an
      App Store provisioning profile for that bundle ID.
    - Run "iPhone (TestFlight)", then install through the TestFlight app.

3. FIRST TEST
  a. Mount: stick on the back of the forearm, IMU on the back of the hand. Keep
     the same position and orientation every session.
  b. App > Practice > Connect.
  c. App > More > Sensors and direction check: hold the arm in each position. Both lines should read about
       Flat, palm down        0  0  1
       Fingers straight up    1  0  0
       Handshake, thumb up    0  1  0  (right arm)   0 -1  0  (left arm)
     If not, edit MAIN_MAP (stick) or HAND_MAP (hand sensor) near the top of
     padel_wrist.ino and upload again. Each number picks a sensor axis
     (1=X, 2=Y, 3=Z); a minus sign flips it. Do this BEFORE trusting any angle.
  d. Check the player's handedness on the Players tab.
  e. Zero: arm flat and level, palm down, wrist straight. Repeat often, because
     angles drift.
  f. Check signs: bend the wrist toward the palm (flexion +), toward the thumb
     (radial +), turn the palm further down or inward (pronation +).
  g. Swing without a ball with "Practice swings" on, then hit balls with it off.
     Adjust ball contact sensitivity on the More > Sensors screen.

4. TARGETS
  Student target: choose player and stroke, press "Record my target", hit 5 good
  swings. The target is their average; the allowed range comes from their spread.
  Pro reference: EMPTY by design. No professional data is included. Have a coach
  or pro wear the device and press "Record pro reference" for each stroke, or type
  values under "Edit target" with the pro switch on. A reference is shared by all
  players on that phone.
  You choose the stroke yourself; the app does not recognise strokes.

BEEPS
  High: good. 600 Hz: bending. 850 Hz: side to side. 1100 Hz: rotation.
  Long low: snap timing. The StickS3 has no vibration motor.
  If several things are wrong, only the first in that order is sounded.

WHAT IS MEASURED (per swing)
  Peak forearm, hand and pronation speed; hand minus forearm speed; snap timing
  and fastest-hand timing; hand speed at contact; forward and follow-through
  time; wrist angles at contact and their range; forearm elevation; shock at
  contact; per player and stroke averages and spread; % in range.
  Export gives one CSV row per swing, plus every sample (5 ms apart, 600 ms
  before contact to 400 ms after).

LIMITS
  - Accuracy is unknown. Compare with video before coaching from the numbers.
  - Very fast smashes may exceed the sensor range (flagged as clipped).
  - Rotation angle is unreliable with the forearm near vertical (flagged).
  - Values are not directly comparable with HackMotion.
  - Phone and stick must stay in Bluetooth range; a swing takes about 2 seconds
    to transfer, so wait before the next one.
  - Data stays on the phone unless you export it. Use initials and get parental
    consent for children.


WHAT THE APP DOES (second version)
  Sports        Padel and Tennis are switched on the Practice tab. Each sport has its
                own strokes, targets, reference slots, drills and history.
  Practice      Live flexion, radial deviation and pronation, zeroing, beeps, targets,
                swing graph, a table of angles at fixed moments (ready, swing start,
                mid forward swing, contact, +50 ms, finish) and all metrics.
  Drills        Starting templates per sport plus your own. A drill counts swings and
                how many land inside the target.
  History       Averages and spread, a progress chart for any metric, text report,
                CSV export.
  More          Sensors, professional reference library (empty, with a template you
                can fill and import), phone vibration, limits, and placeholder screens
                for features not built yet (3D model, video sync, coach dashboard and
                cloud, PDF reports, stroke recognition, level benchmarks, stick vibration).

NOT YET CHECKED
  Built only by Codemagic on request; this version has not been built or run yet.
  Focus metrics and drill templates are starting suggestions, not validated.
  No professional data is included.


PRESETS AND DATA SAFETY (added)
  Presets    More > Professional reference library. A few strokes have a built-in starting
             reference (tap a stroke to see its source). "Use preset" copies it into the
             reference slot; you can then change it with "Edit target", replace it by
             recording a coach, or import a template. Strokes without a preset stay empty on
             purpose: the literature found has no reliable wrist angles for them.
             - Tennis forehand: wrist about 30 degrees extended at contact, +/-15
               (elite IMU study, hand-segment measure).
               https://doi.org/10.3390/s22031283
             - Padel and tennis volleys: firm, near-neutral wrist (+/-20). This is a coaching
               guideline written as numbers, not a measurement.
               https://www.ltapadel.org.uk/play/padel-tips-and-techniques/volleys/
  Storage    Data is saved on the phone after every change. The app keeps the copy from before
             the last write (data.bak) and a daily snapshot for two weeks, and falls back to
             them if the main file is damaged. More > Restore from automatic backup goes back
             to the newest snapshot. Android Auto Backup and iCloud can restore the data after
             a reinstall when the user has them switched on; this is not guaranteed, so keep
             exporting or syncing to an account. Signing out or deleting a player also deletes
             their safety copies.
