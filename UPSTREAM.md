# Upstream

| Directory | Upstream | Remote name | Pinned to | Why |
| --- | --- | --- | --- | --- |
| `apple/` | https://github.com/expo/expo-modules-macros | `expo-macros` | v0.48.0 (337ec7af90) | expo-modules-core 59.0.0 depends on exactly `expo-modules-macros@0.48.0` |
| `android/` | https://github.com/expo/expo-modules-v2-android | `expo-v2-android` | v0.3.2 (b6f8b78) | the version Expo SDK 59 uses |

A RexModule is also a working Expo module, so each half must match the Expo SDK the consuming app runs. The first consumer
runs Expo SDK 59 (expo-modules-core 59.0.0, React Native 0.89.0). Move a pin only together with the consumer's Expo SDK.

Kolibri (Expo's JNI layer, https://github.com/expo/kolibri) is not in this repository. `android/` consumes its published
artifacts, 0.3.2 at this pin.

## How the imports were made

Each upstream was imported with a subtree merge (`git read-tree --prefix=…`), so its history is part of this repository.
`android/` was first imported at upstream `main` (0e1fc5be3e, three breaking commits after v0.3.2) and then set back to
the v0.3.2 tree by the commit "Pin android/ to expo-modules-v2-android v0.3.2". Git therefore considers upstream history
up to 0e1fc5be3e merged already.

## Taking upstream changes

```sh
git remote add expo-macros https://github.com/expo/expo-modules-macros.git      # once
git remote add expo-v2-android https://github.com/expo/expo-modules-v2-android.git
git fetch expo-macros --tags && git fetch expo-v2-android --tags
```

Apple, to a newer release tag:

```sh
git merge -X subtree=apple/ <tag>
```

Android, to a newer release tag:

1. If the tag is at or before 0e1fc5be3e, set the tree directly, as the pin commit did:
   `git rm -r -q android && git read-tree --prefix=android/ -u '<tag>^{tree}'`, then re-apply Rex's own changes under
   `android/` from the previous commit.
2. If the tag is after 0e1fc5be3e, first restore what the pin removed (`git revert <the pin commit>`, resolving against
   Rex's own changes), then `git merge -X subtree=android/ <tag>`.

Keep Rex's own code in new files and directories, and do not rename Expo's packages or identifiers: both upstreams change
daily, and edits in place conflict on every merge.
