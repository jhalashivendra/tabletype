# TableType 0.5 for Mac

Type on a bare desk or use one hand as a trackpad. TableType uses your camera and Apple Vision to track finger movements. In typing mode it uses the last two seconds of motion to suggest English words. Everything runs locally without an account or subscription.

**Start in Practice.** Camera typing is experimental. A single camera can lose sight of a finger or confuse a reach with a tap. Check suggestions before using the app for real text.

![TableType with the camera off](Resources/Preview.png)

Choose **Trackpad** in the toolbar to [move, click, drag and scroll with one hand](Trackpad.md). Trackpad Practice keeps the Mac pointer still until you choose **Control Mac**.

## Build and open the app

Use an Apple silicon Mac running macOS 14 or later with the Swift command-line tools and a camera that can see your hands and desk. Quit any running copy of TableType before rebuilding.

```sh
git clone https://github.com/jhalashivendra/tabletype.git
cd tabletype
./build.sh && open TableType.app
```

The build creates a locally signed app in the project folder. You can try **Practice** with camera access alone.

## Start typing

1. Choose **Tap** with **Predict English words** enabled. TableType uses a US Mac QWERTY layout.
2. Choose **Practice** and **Start camera**. Grant Camera access when macOS asks. Make sure the camera can see your fingertips, knuckles and the desk. If needed, change the screen angle or select another camera in the toolbar settings.
3. Rest both hands in view until the phrase brightens. Type **hey, how are you?** naturally on your desk, including the comma and spaces. Tap a thumb for each space. For the question mark, tap where **/** would be. Shift is optional. The progress bar estimates how much of the phrase matched. No setup text is inserted anywhere.
4. Wait for **Reading motion**. If the final tap was missed, choose **Finish** when available. If there were too few matches, choose **Try again** and type the phrase again. Keep your hands visible. The colored trails show recent movement and the frame counter shows how much history is available. Watch the highlighted suggestion as you type. It can change after you lift your fingers. Tap a thumb to accept it and add a space, or click a spelling.
5. To type outside Practice, choose **Type in apps**. Allow TableType in **System Settings → Privacy & Security → Accessibility** and click **Check access**. macOS may request access again after an update. Click an ordinary editable field in the destination app. The floating panel shows suggestions and a stop button.
6. Press **Control + Option + T** to start or stop. You can also use the menu bar keyboard icon. Closing the Practice window stops capture. In Type in apps, closing the window leaves the camera and floating panel active. Quitting stops both.

The locked keyboard uses a fixed position, angle, key spacing and camera orientation. Switching between Practice and Type in apps, moving your hands, clearing text or briefly leaving the camera view preserves the lock. To change the position, stop the camera, start it again and repeat the phrase. Switching to Trackpad also stops the keyboard session.

## Correct mistakes

**Fix word** is available for the current word or the latest completed word in Practice. Enter the intended spelling on the physical keyboard and choose **Use spelling**. Desk input pauses while you do this. Use 2–24 English letters, with at most two more or fewer letters than detected taps. A close match to the same tap pattern can bring up your spelling later, including in Type in apps. Stopping the camera forgets the examples.

| Action | Result |
| --- | --- |
| Tap Space | Accept the highlighted spelling and add a space. |
| Tap Tab, Option or an arrow | Move between suggestions. The text cursor icon marks the literal spelling. |
| Click a suggestion | Use it immediately, without an extra space. |
| Tap Return | Accept the word. Practice adds a line break. In other apps, Return never sends a message or submits a form. |
| Tap Delete | Remove one pending letter. If the word is finished, backspace once. |
| Tap Shift or Caps Lock | Capitalize the next key or toggle uppercase letters. Shift also selects punctuation. |
| Turn off **Predict English words** in settings | Insert individual keys. Useful for code and uncommon spellings. Finish the pending word first. |
| Click **Copy** | Put the Practice transcript, including the current highlighted suggestion, on the clipboard. |

Command, Control and fn indicate the Mac positions and never issue system shortcuts. Live typing works only in supported editable controls. Some web editors and custom controls will reject it. Secure input and protected fields are blocked when detected. Avoid entering sensitive information.

## When recognition is off

- **Unseen hands or clipped keys** — Check that both hands fit in the camera view. If the laptop camera cannot see the tabletop, select a camera with a clearer view. Turn off automatic camera framing if the picture moves.
- **Wrong position** — Use **Try again** during setup. Once locked, stop and restart the camera to set a new position. Keep the camera and desk still for that session.
- **Number row** — Check that the camera can see the whole top row. With prediction on, a tap near the lower edge of a number key can be held as part of a possible word. The highlighted spelling shows what Space will accept. For exact alphanumeric codes, turn off word prediction.
- **Wrong letters** — Check the suggested spellings. Use **Fix word** in Practice to teach a recurring word, including a name. If you want to see an exact key grid, choose **Hold** or turn off word prediction.
- **Missing taps** — In Practice, try **Tap sounds** on a hard surface. This optional microphone mode uses sound to help time a contact. Noise, a soft desk or a remote microphone can make it worse. Tap sensitivity is in settings.
- **Still unreliable** — Choose **Hold** in Practice. Once both hands have been located, point with one index finger and keep it steady over a key. Move off the key before repeating it.

## How it works

Apple Vision tracks the visible joints of both hands. The starting pose provides a temporary coordinate system. A single tap cannot lock the layout. TableType fits the position, rotation and spacing to the whole setup sequence, allowing missed and extra contacts. It needs at least 15 observations and 12 consistent matches across all four words. Automatic completion requires a matching final question mark. The setup also teaches a neutral hand position and finger preferences for the session.

In predictive Tap mode, the app keeps a rolling two-second history of joint coordinates from every frame that reaches the recognizer. If fingertips jitter but the last finger joints stay clear, it uses those joints to suppress small tracking errors. It increases tap sensitivity only with enough steady frames. It uses motion shared by neighboring fingers to estimate hand drift. It compares individual reaches, bending, release and the path from one contact to the next. A weak movement between two taps can support a missing letter in a likely word. It cannot create output by itself. Later frames can revise uncommitted suggestions. Accepted words stay as entered. Optional sound timing estimates the delay between microphone and camera from recent stops.

A weighted sequence model compares candidate taps with 37,524 English words and 75,005 word pairs. It considers competing fingers, missed or extra taps, transpositions, hand offsets and word breaks. An additional hypothesis can split words around a pause. A dictionary search can recover several missing spaces even without a pause. Pausing alone never posts text. Corrections use dynamic time warping to match similar sequences in memory. Learning can change suggestions while the key boundaries stay fixed.

The [SymSpell frequency dictionaries](https://github.com/wolfgarbe/SymSpell#frequency-dictionary) supply the frequency data. See the bundled [notices](Resources/Lexicon-LICENSE.txt).

## Privacy and focus

Camera, microphone and system typing start off. TableType saves settings such as the selected camera, tap sensitivity and input method. It does not record camera or microphone input or upload typing. Practice text remains in memory until cleared or the app quits. The clipboard is written only when you click Copy. The app registers one global shortcut. It checks destination identity and editability without reading field contents. Changing apps while typing outside Practice discards an unfinished word. The destination app handles delivered text according to its own settings.

## Tests and replay

Run the typing and trackpad checks from the project directory.

```sh
./test.sh --repeat
./test-trackpad.sh
```

The test suite uses simulated landmarks, taps, timing, typing errors and mock output. The optional UI test uses `./preview.sh` followed by `build/preview`. The video replay tool can compare a short local clip with known text without opening live devices or typing into an app.

```sh
./replay.sh --help
./replay.sh /path/to/clip.mp4 --rotate left --reference 'your expected text'
```

Start the recording with the setup phrase and exclude it from your expected text. For older recordings, the replay-only flag `--seed-only` freezes the initial estimate without the phrase. Omit the rotation for an upright clip. The expected text is used only to score the result. Replay prints recognized text locally. Avoid sensitive clips.

## Results and limits

| Test | Observed result |
| --- | --- |
| Simulated setup across three camera perspectives | All 2,430 number-key centers mapped to the intended digit despite changes in angle, spacing, missed taps, extra taps and noise. The largest error was 0.150 key widths. |
| Simulated 30 fps front camera | All 17 setup taps passed through the gesture detector and the next tap typed 5. The keyboard also stayed fixed while both hands moved to the number row, left the picture and returned. |
| Number keys with prediction on | All ten individual digits, 1234567890 and test7 passed, including off-center contacts. |
| Offset setup with uneven hand reach | The fitted plane placed 478 of 480 simulated number keys correctly across 48 typing positions. |
| Simulated full keyboard, 0.38 key widths of random error per axis and accurate thumb spaces | 181 of 219 correct words with prediction, compared with 39 with prediction off. Protecting number keys can reduce recovery of letter taps that land in the number row. |
| Eight simulated sentences with all internal spaces missing | All eight recovered with 900 ms gaps, seven recovered at uniform 150 ms intervals. Pauses inside ordinary words preserved all eight control sentences. |

### Movement replay

These are word edit counts for the same simulated movements in both versions. Each row has 96 intended words. Lower counts are better. The tests use a known desk projection and feed two hands at 30 frames per second through the controller. They start after calibration and simulate fingertip noise with consistently tracked finger joints. The shallow tests use separate sentences and seeds.

| Test | 0.4 word edits | 0.5 word edits |
| --- | ---: | ---: |
| Normal taps, steady hands | 5 | 0 |
| Normal taps, drifting hands | 21 | 3 |
| Normal taps, variable reach | 43 | 2 |
| Shallow taps, steady hands | 42 | 19 |
| Shallow taps, drifting hands | 63 | 25 |
| Shallow taps, variable reach | 62 | 46 |

The regular run also typed all 30 requested digits, with no extra taps during 720 still frames or 720 sliding frames. Two separate end-to-end tests start before calibration. After the phrase, they shift the hands 0.75 key widths in either direction and check that the correct word is recovered while the desk projection stays fixed.

**Real video remains a limitation.** An older overhead recording has no setup phrase. Using the replay-only initial pose estimate, both versions made five normalized word errors across six reference words with camera-only prediction. Normalized character errors changed from 24 of 32 to 23 of 32. That recording cannot verify calibrated laptop performance. The tests did not use a live laptop camera or external text field.
