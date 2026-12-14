# AlarmClock

## Features

- **AlarmKit**: alarms ring at the set time through silent mode, on the lock screen and in the Dynamic Island, even when the app is closed.
- **Repeat**: weekly on chosen days, or once on a specific date and time (any date, also the day after tomorrow or later).
- **Sound** (per alarm):
  - **Default**: the system alarm sound. New alarms start with this.
  - **One sound**: an imported sound file or a song exported from the music library (songs with DRM can't be used).
  - **Random**: one sound drawn from a folder you pick in the Files picker (searched recursively) and / or from imported sounds. Recently played sounds are skipped. With nothing to draw from (no folder picked, empty folder, nothing downloaded), the alarm plays the default sound.
- **iCloud Drive folders**: the files are requested for download when the folder is picked. Drawing never downloads a sound file: files that are not on the device at that moment are skipped (logged). Listing a folder whose own listing is not on the device may still wait for iCloud Drive (not tested). The folder screen shows how many files are downloaded.
- **Stop button**: stops the alarm and, for a weekly random alarm, draws the next sound without opening the app.
- **Snooze button** (optional, 1–30 minutes): stops the alert and registers a one-shot alarm after the set minutes, without opening the app. A random alarm draws a new sound for it. Pending snoozes appear in the "Snoozed" section and can be cancelled.
- **Opening the app** draws the next sound of every random alarm again.
- **Time zone correction** for one-time alarms (registered as an absolute time): checked at launch, by a background refresh, and on the system time zone change notification.
- **Diagnostics**: app version and device, alarm permission, the app's alarms matched against AlarmKit's registrations, orphan registrations (can be removed), and the log.
- **Log** with level (Info / Warning / Error) and category, exported as a text file to Documents/Log and the share sheet.

## Structure

- Source/App: `AlarmClockApp` (scene, LiveContainer check, background task registration) and App/Intents (`StopAndOpenIntent`, `SnoozeAndOpenIntent`)
- Source/Models: `AlarmItem` (one alarm) and `AlarmAppState` (@Observable app state shared through the environment)
- Source/Services: AlarmKit (`AlarmService`), work done by the intents (`BackgroundAlarmTasks`), storage (`AlarmStorage`), sounds (`SoundLibraryService`, `SoundFolderAccess`), time zone (`TimeZoneWatcher`), log (`EventLog`), environment (`RuntimeEnvironment`, `DeviceInfo`)
- Source/Views: the screens

## How the sound reaches AlarmKit

AlarmKit plays custom sounds only from Library/Sounds in the app's container. Imported sounds are stored there as `{UUID}.{ext}`. A sound drawn from the picked folder is copied there as `prepared-{alarmID}.{ext}`; the folder is opened through a security-scoped bookmark each time a sound is drawn (also from the intents, without the UI). Files that are not downloaded are recognized by the SF_DATALESS flag (lstat) and skipped, so a draw never waits for iCloud Drive.

Each edit registers the alarm again under a new ID (reusing an ID right after cancel fails, see [systemBehavior.md](api/systemBehavior.md)). For alarms that are already registered, only the content of the prepared file is replaced, because AlarmKit reads the file again at each firing.

## LiveContainer

Inside LiveContainer, AlarmKit treats LiveContainer as the owner of the alarms: the stop / snooze intents are not resolved, custom sounds are looked up in LiveContainer's container, and the background task identifier is not permitted. The app therefore shows a notice on every launch and blocks its screens. It detects LiveContainer by the `LC_HOME_PATH` environment variable.

## Saved data

UserDefaults:

- `alarms_v1`: the alarm list (JSON)
- `lastKnownTimeZone`: time zone at the last check
- `SoundLibrary.entries`: imported sounds (file name and display name)
- `SoundHistory.<alarm ID>`: recently drawn file names per alarm
- `EventLog.entries`: the log (up to 600 entries)
- `TimePickerStyleOption`: wheel or dial

Files: Library/Sounds (imported and prepared sounds), Documents/Log (exported logs).

## Install and test

1. Build with GitHub Actions (`.github/workflows/build-ipa.yml`) and install the IPA with SideStore.
2. Allow alarms when asked.
3. Create an alarm a few minutes ahead with the default sound and check that it rings; then try Snooze and Stop.
4. Switch the sound to Random, choose a folder "On My iPhone / iPad" with a few sound files, and check the number of sounds shown under the folder. Open Diagnostics and check "Candidates" and "Next sound file".
5. After a firing, open Diagnostics again: "Next sound file" should show a new update time.
6. iCloud Drive: in the Files app, choose "Remove Download" for a few files of a folder, then pick that folder in Random. The folder screen should show them as not downloaded and, after Refresh, as downloaded. Turn on airplane mode, remove a download again, and press Stop on a ringing alarm: the log should show "Skipped 1 file(s) that are not downloaded" and no wait.
7. To share the log: Diagnostics > View log > share button.

## Known limits

- iOS 26 or later only (AlarmKit).
- MP3 and M4A may not ring on iOS 26.0 (a reported bug, better from 26.1). WAV, AIFF, CAF and FLAC were confirmed.
- iCloud Drive files are downloaded only when the folder is picked. Files removed from the device later (Remove Download in the Files app; whether iOS also removes them by itself is not confirmed) are skipped until they are downloaded again (pick the folder again, or choose Keep Downloaded for the folder in the Files app; apps can't set Keep Downloaded, per Apple DTS). Not tested on a device yet.
- If the folder is moved or deleted, the bookmark can no longer be resolved and the alarm plays the default sound (logged). Pick the folder again.
- With alarm permission denied, alarms can't be registered; change it in Settings.
