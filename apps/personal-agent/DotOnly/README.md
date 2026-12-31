# TUTU Dot for standard iOS 16+

Use the TutuDot-1.7-iOS16-unsigned artifact, unzip once, and sign the IPA with your own Apple development identity and provisioning profile in a trusted sideload tool. Install on a provisioned phone and enable Developer Mode or trust your developer identity if iOS prompts. Renew provisioning before expiry. Keep the same bundle identifier and signing team for Keychain continuity. This is not an App Store or distribution-signed build.

Open the sliders, enter your HTTPS dots-bridge base URL (without /api/messages) and API key, and connect. Only the default channel is used. No production endpoint or credentials are embedded. Keychain stores the address and key together on this device. Enter the key again when changing the address. Removing the connection deletes this record. Messages and pending request IDs live in memory only. Reconnect resumes a pending request or retries an uncertain submit with its original idempotency key. Stopping locally does not recall a submitted message. Use Files in the TUTU profile to import a local portrait.

From apps/personal-agent on macOS with Xcode 26 run `bash scripts/build_dot_only.sh`. The host fixture uses only loopback and synthetic credentials. The iPhoneOS executable uses HTTPS only, an explicit source allowlist and no special entitlements. CI verifies the archive, architecture, dependencies and absence of a signature. No device or production Dot validation.

### 1.5 profile and layout

Use the top left menu to sync an appearance or inspect the installed revision.
On connection and foreground verification, a separate default-channel session sends
`/tutu-profile-sync v1` if due (15 min freshness, 24 h cache lifetime at refresh,
3 min error cooldown). Only name and appearance are requested. Changing credentials
invalidates the cache. The local portrait remains visible on mismatch or failure.
Tap the portrait or + to install a replacement. The app never downloads artwork.
For a compatible authorized local export, add `--pink-bow --double-highlights`
to the converter. This emits TUTUPK1 with a little-endian UInt32 JSON length,
up to 4096 bytes of manifest, and six-layer TUTUM02 data. Only compatibility 3
and SDK 0.24.0 are supported. Payload SHA-256 detects corruption, not authorship.
Older untagged portraits are local overrides. Highlight positions follow the
paired eye anchors. Lighting, fibers and animation remain independent approximations.

Design14 is a manual baseline. Tests/DotOnly/render.sh captures light/dark
loopback chat and measures synthetic portrait motion on the iOS 26 simulator.
Phone and microphone are availability notices. Inline Markdown only. No read receipts.

### Optional local portrait before signing

The unsigned generic IPA does not contain artwork. For an authorized local pack, add it to `Payload/TutuDot.app/TutuLocalPortrait.tutumesh` **before signing** the IPA. It is read from the app's own signed bundle, without Files or a security-scoped URL. Existing locally imported portraits take priority, and removal stays removed until the user selects 使用内置头像. Never include proprietary or private portrait data in GitHub, CI, or a public release.

### 1.6 local attachments

Use + for Camera, Photos or Files. Use the top portrait for avatar imports.
One local preview at a time, up to 10 MiB. JPEG, HEIC and PNG have a
64 megapixel cap. PDF displays page one, UTF-8 TXT displays an excerpt.
No upload, persistent copy or message metadata is created. Remove the
preview to resume text sending. Files requires a working system provider
and a readable selection. If unavailable after sideloading, check the
provider, download locally or choose a photo with Photos. P12 signing
alone does not guarantee access. No signing key is needed for troubleshooting.

The verified POST /api/messages contract carries text, channel, optional
subscription ID, metadata and idempotency key. To enable attachments later,
the bridge needs authenticated capability discovery, scoped upload and
deletion with size/type limits and expiry, a documented message attachment
reference, authorization for the intended receiver, and delivery/error
acknowledgements. Do not place bytes, paths or access tokens into text or metadata.

### 1.7 layout and verification

Design17 places the short transcript immediately above the measured composer.
The scrolling region extends beneath the glass. A jump button returns from
history. The attachment panel tracks multiline drafts, with local selection
and preview only. The portrait pauses behind pickers and continues to use the
existing private bundle or user import. No new SDK, account access, call,
receipt, upload or account navigation capability is implied.

The simulator compares synthetic chat frames with the 1.6 artifact if still
available and measures the three leading icon clusters independently. The
reference app, personal mesh and user screenshots are never part of CI.

### Explicit pending reply recovery

After an acknowledgement, Dot-only saves at most one request ID, creation
timestamp and connection authentication tag in protected Application Support,
excluded from backups. The tag binds the ID and timestamp to the exact endpoint,
current credential and default channel. The receipt never stores an API key,
message, attachment, cursor or replayable submission. Profile sync is excluded.

On launch, tap 恢复等待（不重发） to validate the channel and replay responses
from sequence zero, or 清除本机回执 to discard without cancelling the server.
Recovery does not submit a chat or refresh the profile. A transient failure
keeps the pending ID for reconnect. Completion, cancellation, account changes
and logout clear it. A receipt older than 24 hours, malformed or mismatched
is discarded on access. There is no recovery before an acknowledgement,
after deletion, or after a terminal response has been handled.

Run bash scripts/build_dot_only.sh with Xcode 26. Tests/DotOnly/fixture.py
launches separate processes for acknowledged progress, manual recovery after
a failed read, and discard/cancellation/expiry/scope isolation. It asserts one
submission and a zero cursor across launches. No service credentials needed.
