# Local mesh portrait experiment

This is an independent, static projection of a small resource subset. Supply only resources you are entitled to use. No SDK, app binary, account data, character files or converted portraits are distributed. Work outside the checkout and keep both the inputs and output private. Do not attach them to issues or CI.

With Python 3.9+ run the following locally against an exported resource directory.

```sh
python3 orbit.py /path/to/bundle ~/portrait.tutumesh --pink-bow
```

The directory must contain OrbitResources/{descriptor.json,native-resources.bin,reference-characters.json,resources.orbitpack} and, for the optional bow, OrbitThumbnails/resources.orbitpack. The tool reads these fixed names only and creates a new file. In the Dot-only profile import the .tutumesh file via Files. The app projects the triangles once and saves a protected PNG thumbnail. Original meshes are not retained in app storage or sent to Dot. Remove the portrait in the profile to return to an import prompt.

## Scope and evidence

Only the observed SDK 0.24.0 schema 2 compatibility 3 layout is targeted. ORBMNF4 path order is checked against the descriptor. ORBAPPL1 uses a length-delimited directory and XZ blocks with SHA-256 of expanded groups. An opaque flagged slot is skipped, never rendered. ORBPRST1 hashes are checked but pose semantics are not decoded. ORBITM04/05 support is limited to the 24-byte vertex variant with 16-bit indices, little-endian byte planes and ZigZag deltas. Only position XYZ and triangle indices are used. Two candidate ORBFACE3 anchor triples position the oval parts. ORBPICK1 grid placement informs the optional bow. These associations are inferred from one export. Hash checks are consistency checks, not source authentication.

The white reference has a fur material but no bow. Pink is an explicit styling choice. The projection uses approximate depth shading with the reference roughness, not a fur shader. No account lookup, inferred personal identity, official runtime, live poses or animation parity. Import is two-stage. The app does not accept a raw IPA or raw Orbit pack.

Run `python3 test_orbit.py` for synthetic parser and C renderer tests. The simulator uses only generated diamonds and verifies import, persistence, live motion and reduced-motion frames. Verify real resources only in a private offline workspace.
