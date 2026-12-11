# Security policy

## Supported versions

Security fixes target the latest published release of `flutter_cyanbridge`.

## Reporting a vulnerability

Do not open a public issue for a suspected vulnerability. Report it privately
through GitHub's
[private vulnerability reporting](https://github.com/devsoluxhq/flutter-cyanbridge/security/advisories/new).

Please include:

- the affected version and platform (Android or iOS, OS version, device);
- the affected API or native component;
- steps to reproduce, or a proof of concept;
- the impact you expect.

Leave out real device credentials, hotspot passwords, firmware download URLs and
personal media.

## Scope

In scope: the Dart API, the Kotlin and Swift adapters, generated bindings, the
example app and the build configuration in this repository.

The bundled HeyCyan Android SDK and QCSDK iOS framework are vendor binaries that
this project cannot patch. Report issues found in them here as well, so they can
be assessed and, where appropriate, passed on to the vendor.
