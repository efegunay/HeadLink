# HeadLink privacy policy

HeadLink does not collect, store or share any personal data.

- **Camera.** The iPhone app uses the TrueDepth (Face ID) camera through Apple's ARKit to measure
  the angle and position of your head. Images never leave the phone and are never saved. Only
  numbers (head angles and position, about 60 times a second) are sent.
- **Mac camera (optional, experimental).** If you choose the Mac Camera source, the Mac app reads the camera
  and Apple's Vision framework finds your face on the Mac. Frames are processed in memory and
  never stored or sent anywhere; only the resulting head angles go to HeadLink's own service.
- **Headphone motion (optional, experimental).** If you choose the AirPods source, the Mac app reads
  the head motion sensors of your headphones through Apple's Core Motion. The head angles are used on
  the Mac only and never stored or sent anywhere except to HeadLink's own service on the same Mac.
- **Local network.** Those numbers go directly to your own Mac on your local network. Nothing is
  sent to the internet, to the developer, or to any third party.
- **Pairing.** The pairing key you scan from your Mac is stored only on your iPhone and your Mac,
  and is used to sign the head-pose packets so that only your phone can move your camera.
- **Update check.** Once a day the Mac app asks GitHub for the version number of the latest
  HeadLink release, to tell you when an update is available. Nothing about you or your use is
  sent; like any web request, GitHub sees your IP address.
- **No analytics, accounts, ads or tracking.**

Questions: open an issue on the HeadLink GitHub repository.
