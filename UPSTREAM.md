# Upstream

| Directory | Upstream | Remote name |
| --- | --- | --- |
| `apple/` | https://github.com/expo/expo-modules-macros (main) | `expo-macros` |
| `android/` | https://github.com/expo/expo-modules-v2-android (main) | `expo-v2-android` |

Each was imported with a subtree merge (`git read-tree --prefix=…`), so its history is part of this repository.

To take upstream changes:

```sh
git remote add expo-macros https://github.com/expo/expo-modules-macros.git      # once
git remote add expo-v2-android https://github.com/expo/expo-modules-v2-android.git
git fetch expo-macros main && git merge -X subtree=apple/ expo-macros/main
git fetch expo-v2-android main && git merge -X subtree=android/ expo-v2-android/main
```

The imported commit of each is in its import commit's message.
