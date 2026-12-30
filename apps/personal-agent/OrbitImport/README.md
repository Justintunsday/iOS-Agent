# Local animated mesh portraits

This is an independent, native software renderer of a small resource subset. Supply only resources you are entitled to use. No SDK, app binary, account data, character files or converted portraits are distributed. Work outside the checkout and keep both the inputs and output private. Do not attach them to issues or CI.

With Python 3.9+ run the following locally against an exported resource directory.

```sh
python3 orbit.py /path/to/bundle ~/portrait.tutumesh --pink-bow
```

The directory must contain OrbitResources/{descriptor.json,native-resources.bin,reference-characters.json,resources.orbitpack} and, for the optional bow, OrbitThumbnails/resources.orbitpack. The tool reads these fixed names only and creates a new file. In TUTU Dot 1.3, open the profile and import the .tutumesh via Files. Version 2 stores fit anchors, roughness, reflectance and normals alongside positions and triangles. The protected local file is kept to render again on launch. Remove the portrait in the profile to delete the local copy. Version 1 meshes and ordinary images still work as static portraits. Reimport a v2 file to activate live rendering. Pass --legacy when converting for 1.2.

Live.c rerasterizes 256 × 256 RGBA frames on a serial worker using an orthographic camera, per-layer depth buffers, interpolated normals, a matte lighting model and procedural short fibers. Activity selects a locally designed gaze and motion clock. Tap the large profile preview to trigger a reaction. Reduce Motion, inactive scenes and covered views use a static frame. Only the Dot-only variant links the renderer.

## Scope and evidence

Only the observed SDK 0.24.0 schema 2 compatibility 3 layout is targeted. ORBMNF4 path order is checked against the descriptor. ORBAPPL1 uses a length-delimited directory and XZ blocks with SHA-256 of expanded groups. An opaque flagged slot is skipped, never rendered. ORBPRST1 hashes are checked but pose semantics are not decoded. ORBITM04/05 support is limited to the 24-byte vertex variant with 16-bit indices, little-endian byte planes and ZigZag deltas. The M04 normal components are floats. In the tested M05 variant the Z word is interpreted as a modular residual relative to the bits of float32(sqrt(max(0, 1−nx²−ny²))). Up to eight invalid normals per part can be repaired by area-weighted incident triangles. ORBFACE3 records are checked for unique keys, paired triples and identity bases. The v2 fit uses a unique pair matching the side tags, oval mesh vertex counts and minimal four-byte suffix. The older first-record fit remains only for --legacy. The suffix appears to exclude extra parts, but its precise semantics are unconfirmed. No sequence or timing semantics are inferred. ORBPICK1 grid placement informs the optional bow. These associations are inferred from one export. Hash checks are consistency checks, not source authentication.

The white reference has a fur material but no bow. Pink is an explicit styling choice. The approximation uses observed material parameters but does not reproduce the proprietary shader or rig. No account lookup, inferred personal identity, official runtime or animation parity. Import is two-stage. The app does not accept a raw IPA or raw Orbit pack.

Run `python3 test_orbit.py` for synthetic parser and C renderer tests. The simulator uses only generated diamonds and verifies import, persistence, live motion and reduced-motion frames. Verify real resources only in a private offline workspace.
