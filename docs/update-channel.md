# Module update channel (`updateJson`)

KernelSU and Magisk both read the `updateJson` key from `module.prop` and GET that
URL when the module list is shown. The response is a four-field document:

```json
{
  "version": "v1.1.6",
  "versionCode": 25,
  "zipUrl": "https://.../universal_MiPushZygisk_v1.1.6_release.zip",
  "changelog": "https://.../mipush-zygisk-changelog.md"
}
```

The manager offers the update only when `versionCode` is greater than the installed
one **and** `zipUrl` is non-empty (KernelSU `ModuleRepositoryImpl.checkUpdate`);
`version` and `changelog` are display-only. Magisk uses the identical schema, so a
single manifest serves both.

## The channel is owned by the framework release

The Zygisk zips are built from the pinned source and attached to the
**MiPushFramework** release (`universal_MiPushZygisk_vX.Y.Z_release.zip` and the
per-ABI siblings). Publishing a second set from this repo would duplicate assets
and split the version axis, so this repository creates no releases of its own. It
only has to keep the module.prop line intact:

```
updateJson=https://gitlab.com/magisk3171/MiPushFramework/-/releases/permalink/latest/downloads/mipush/mipush-zygisk-update.json
```

`scripts/check_update_channel.sh` (wired into `check:zygisk`) fails when that line
disappears or drifts, and `build.sh` refuses to package a zip whose rewritten
module.prop lost it.

## Who writes the manifest

`MiPushFramework` → `scripts/release/gen_zygisk_update_json.sh`, called from
`publish_mipush_release.sh` for every tag:

* reads `version` / `versionCode` out of the `module.prop` **inside the packaged
  zip**, so the manifest can only advertise what the artifact really installs;
* refuses a tag that disagrees with the packaged version, and refuses a zip whose
  `updateJson` is not the permalink above (stale pin);
* writes `mipush-zygisk-update.json` + `mipush-zygisk-changelog.md` into the
  release asset directory, which the shared release publisher uploads and links
  with `/mipush/...` direct asset paths — that is what makes the permalink resolve;
* on a tag where the Zygisk build was skipped, re-publishes the manifest the
  previous release still advertises, so the permalink never 404s.

## Constraints worth remembering

* Both URLs must be HTTPS: the managers fetch the manifest unattended.
* The device holds no token; both the manifest and the zip are anonymous release
  assets of a public project.
* Debug builds carry the same `versionCode` as the release they were cut from, so
  they do show a newer release once one exists; that is intended on test devices.
