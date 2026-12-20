# Camera trackpad

Look for **Trackpad** in the main window, just left of the settings sliders. If it is missing after an update, copy any practice text you want to keep, press **⌘Q** to quit TableType fully and reopen **TableType.app** from the TableType folder.

![The Trackpad button beside the settings sliders in the main window](Resources/TrackpadButton.png)

Choose **Trackpad** in the TableType toolbar, then **Start camera**. Start with **Practice** to try gestures without moving the Mac pointer. Keep one hand in view, with your thumb and index finger apart and the remaining fingers curled. The camera needs to see your fingertips and knuckles. Either hand works.

![TableType trackpad in Practice](Resources/Trackpad.png)

| Action | Gesture |
| --- | --- |
| Move | Point with your index finger and move your whole hand. Slow down for finer control. |
| Click | Let your hand settle, touch your thumb to your index fingertip, then separate them. In Practice, the purple dot marks where you clicked. |
| Drag | Hold the pinch for about a third of a second. Move your hand, then release the pinch. |
| Scroll | Extend your index and middle fingers together and move them. The grid moves in Practice. |
| Pause and reposition | Spread all your fingers, move your hand back to a comfortable spot and point again. |

### Clicking small targets

TableType follows your knuckles so bending your index finger has less effect on the pointer. In Practice, a green ring appears at the tip of the pointer when your hand steadies. Pinch there, then release. The pointer stays in place as your fingers close and reopen. Holding still alone never clicks.

If you take longer to pinch, a stationary hold still counts as a click on release. To drag, keep pinching and move your hand once **Move your hand to drag** appears.

Adjust **Pointer speed** under the practice area. If movement feels reversed, use the settings button to change mirroring or vertical direction. Stop the camera before changing devices.

## Use the Mac pointer

Select **Control Mac** when ready. If prompted, allow TableType in **System Settings → Privacy & Security → Accessibility** and click **Check access**. In this mode, gestures can click items in any app. Use **Practice** to return to the test area.

**Control + Option + T** toggles capture if the shortcut is available. You can also stop from the menu bar or close the trackpad window. Stopping returns the trackpad to Practice. Switching between **Keyboard** and **Trackpad** stops the camera. Finish any pending word before switching, since stopping typing clears unfinished words and session corrections.

The camera runs locally. Trackpad mode uses no microphone and saves no images. It estimates finger positions from a single camera, so poor lighting or overlapping fingers can cause missed or unintended gestures. If tracking is lost during a drag, TableType releases the button.

## Test without a camera

Run `./test-trackpad.sh` in the TableType folder to test simulated clicks on a 12-point target, slow adjustments, cancelled pinches, permission handling, drag cleanup and recorded Quartz event objects. The tests never send pointer events to the desktop. They do not measure live recognition or verify delivery to other apps.
