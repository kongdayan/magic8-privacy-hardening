The 18 exact package names, display labels and vendor groups in `targets.tsv` are
adapted from TelemetryCleaner by Eynnzerr:

- Repository: https://github.com/Eynnzerr/TelemetryCleaner
- Reviewed main commit: `1c32a451350c91bc5af9927e64bc8088d08b0b0b` (2026-12-08)
- File: `app/src/main/java/com/eynnzerr/telemetrycleaner/data/PackageDirectory.kt`
- Release reference: `v1.6`, commit `ccb5b4ef2e987f94daca5c3db4d67dac6577c701`
- License: MIT, Copyright (c) 2026 Eynnzerr. Full terms: `LICENSE.TelemetryCleaner`.

This module's shell transaction controller and Binder adapter are new code under
the repository MIT license. No upstream APK, binary, Android application source,
or upstream automatic-uninstall logic is bundled. The directory is a set of
candidate package identities, not proof that every package is unwanted or that
stopping it has no effect on registration or carrier services.
