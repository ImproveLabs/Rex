
### 1

| op | mechanism | HotSpot min/med | Quest 3 min/med | B/op (HotSpot/Quest 3) |
|---|---|---|---|---|
| R->K add(Int,Int) | CallStaticIntMethodA, env passed in | 137.4 / 139.8 | 72.2 / 73.0 | 0/0 |
| R->K add(Int,Int) | CallStaticIntMethod (varargs) | 137.0 / 137.9 | 84.5 / 85.6 | 0/0 |
| R->K add(Int,Int) | CallIntMethodA virtual (final class) | 144.1 / 152.5 | 109.1 / 110.9 | 0/0 |
| R->K add(Int,Int) | CallNonvirtualIntMethodA | 144.4 / 149.5 | 91.6 / 94.3 | 0/0 |
| R->K add(Int,Int) | CallIntMethodA via interface method id | 147.0 / 152.4 | 121.3 / 124.9 | 0/0 |
| R->K add(Int,Int) | static + GetEnv per call | 145.7 / 160.9 | 184.0 / 191.3 | 0/0 |
| R->K add(Int,Int) | static + AttachCurrentThreadAsDaemon per call | 143.9 / 156.9 | 76.7 / 78.3 | 0/0 |
| R->K add(Int,Int) | static + AttachCurrentThread per call | 145.2 / 147.9 | 76.7 / 78.7 | 0/0 |
| R->K add(Int,Int) | static + env from C __thread | 142.3 / 143.6 | 69.8 / 71.7 | 0/0 |
| R->K add(Int,Int) | GetEnv alone | 4.3 / 4.3 | 69.9 / 70.7 | 0/0 |
| R->K add(Int,Int) | AttachCurrentThreadAsDaemon alone (attached thread) | 3.7 / 3.8 | 6.7 / 6.8 | 0/0 |
| R->K add(Int,Int) | AttachCurrentThread alone (attached thread) | 3.8 / 3.8 | 6.8 / 6.9 | 0/0 |
| R->K add(Int,Int) | __thread env read alone | 0.9 / 0.9 | 1.9 / 1.9 | 0/0 |

### 2

| op | mechanism | HotSpot min/med | Quest 3 min/med | B/op (HotSpot/Quest 3) |
|---|---|---|---|---|
| K->R add(Int,Int) | external fun | 2.8 / 2.8 | 31.7 / 33.2 | 0/0 |
| K->R add(Int,Int) | @FastNative | 2.8 / 3.0 | 9.9 / 10.2 | 0/0 |
| K->R add(Int,Int) | @CriticalNative | 2.8 / 3.9 | 2.5 / 2.5 | 0/0 |

### 3a

| op | mechanism | HotSpot min/med | Quest 3 min/med | B/op (HotSpot/Quest 3) |
|---|---|---|---|---|
| R->K string ascii 16 B | NewStringUTF + call | 276.9 / 306.0 | 241.1 / 257.1 | 56/32 |
| R->K string ascii 16 B | NewString (UTF-16, transcoded in native) + call | 283.2 / 300.4 | 260.9 / 269.4 | 56/32 |
| R->K string ascii 16 B | memcpy to direct buffer + Kotlin String(bytes,UTF_8) | 165.6 / 209.6 | 351.1 / 377.4 | 56/32 |
| R->K string ascii 16 B | memcpy to direct buffer + Kotlin String(bytes,ISO_8859_1) | 154.4 / 166.9 | 263.3 / 284.2 | 56/32 |
| R->K string ascii 16 B | NewByteArray+SetByteArrayRegion + Kotlin String(bytes,UTF_8) | 304.7 / 306.9 | 461.4 / 486.3 | 88/64 |
| R->K string ascii 16 B | NewStringUTF alone (no call) | 138.4 / 144.8 | 150.8 / 158.1 | 56/32 |
| R->K string ascii 16 B | NewString alone (no call) | 145.5 / 149.5 | 167.2 / 179.5 | 56/32 |
| R->K string non-ASCII 16 chars (32 B) | NewStringUTF + call | 293.4 / 300.6 | 296.6 / 311.1 | 72/48 |
| R->K string non-ASCII 16 chars (32 B) | NewString (UTF-16, transcoded in native) + call | 283.3 / 287.5 | 248.6 / 262.4 | 72/48 |
| R->K string non-ASCII 16 chars (32 B) | memcpy to direct buffer + Kotlin String(bytes,UTF_8) | 220.4 / 232.9 | 412.6 / 426.7 | 200/48 |
| R->K string non-ASCII 16 chars (32 B) | NewByteArray+SetByteArrayRegion + Kotlin String(bytes,UTF_8) | 335.4 / 358.9 | 543.4 / 590.0 | 248/96 |
| R->K string non-ASCII 16 chars (32 B) | NewStringUTF alone (no call) | 158.2 / 161.2 | 207.4 / 217.2 | 72/48 |
| R->K string non-ASCII 16 chars (32 B) | NewString alone (no call) | 145.0 / 150.2 | 168.5 / 175.0 | 72/48 |
| R->K string ASCII 1 KiB | NewStringUTF + call | 734.3 / 806.5 | 2748.8 / 2960.9 | 1064/1040 |
| R->K string ASCII 1 KiB | NewString (UTF-16, transcoded in native) + call | 1528.8 / 1752.7 | 4617.1 / 4824.6 | 1064/1040 |
| R->K string ASCII 1 KiB | memcpy to direct buffer + Kotlin String(bytes,UTF_8) | 210.8 / 260.1 | 4994.3 / 5210.0 | 1064/1040 |
| R->K string ASCII 1 KiB | memcpy to direct buffer + Kotlin String(bytes,ISO_8859_1) | 193.8 / 196.7 | 1848.7 / 2026.2 | 1064/1040 |
| R->K string ASCII 1 KiB | NewByteArray+SetByteArrayRegion + Kotlin String(bytes,UTF_8) | 375.1 / 383.7 | 5752.6 / 6140.1 | 2104/2080 |
| R->K string ASCII 1 KiB | NewStringUTF alone (no call) | 594.4 / 598.5 | 2623.0 / 2805.3 | 1064/1040 |
| R->K string ASCII 1 KiB | NewString alone (no call) | 1369.6 / 1402.9 | 4354.3 / 4520.0 | 1064/1040 |
| R->K string non-ASCII 1 KiB (512 chars) | NewStringUTF + call | 1207.2 / 1253.1 | 3282.0 / 3376.1 | 1064/1040 |
| R->K string non-ASCII 1 KiB (512 chars) | NewString (UTF-16, transcoded in native) + call | 803.2 / 831.9 | 1977.2 / 2061.4 | 1064/1040 |
| R->K string non-ASCII 1 KiB (512 chars) | memcpy to direct buffer + Kotlin String(bytes,UTF_8) | 948.7 / 960.5 | 4112.9 / 4299.2 | 4168/1040 |
| R->K string non-ASCII 1 KiB (512 chars) | NewByteArray+SetByteArrayRegion + Kotlin String(bytes,UTF_8) | 1078.7 / 1136.0 | 5056.1 / 5283.7 | 5208/2080 |
| R->K string non-ASCII 1 KiB (512 chars) | NewStringUTF alone (no call) | 1075.3 / 1226.1 | 3179.3 / 3318.3 | 1064/1040 |
| R->K string non-ASCII 1 KiB (512 chars) | NewString alone (no call) | 660.9 / 744.9 | 1834.3 / 1946.3 | 1064/1040 |

### 3b

| op | mechanism | HotSpot min/med | Quest 3 min/med | B/op (HotSpot/Quest 3) |
|---|---|---|---|---|
| K->R string ascii 16 B | GetStringUTFChars+Release (FastNative) | 96.7 / 111.9 | 65.0 / 65.8 | 0/0 |
| K->R string ascii 16 B | GetStringCritical + native UTF-16->8 (FastNative) | 177.2 / 195.8 | 93.4 / 96.8 | 0/0 |
| K->R string ascii 16 B | GetStringChars + native UTF-16->8 (FastNative) | 180.2 / 182.7 | 108.0 / 110.5 | 0/0 |
| K->R string ascii 16 B | GetStringRegion + native UTF-16->8 (FastNative) | 111.1 / 112.8 | 48.9 / 49.4 | 0/0 |
| K->R string ascii 16 B | GetStringUTFLength+GetStringUTFRegion (FastNative) | 169.5 / 174.6 | 44.0 / 44.9 | 0/0 |
| K->R string ascii 16 B | encodeToByteArray + GetByteArrayRegion (FastNative) | 105.7 / 136.6 | 136.4 / 152.8 | 32/32 |
| K->R string ascii 16 B | encodeToByteArray + GetPrimitiveArrayCritical (FastNative) | 148.8 / 153.0 | 282.3 / 306.4 | 32/32 |
| K->R string ascii 16 B | encodeToByteArray + put into direct buffer + CriticalNative | 15.2 / 16.1 | 202.0 / 215.7 | 32/32 |
| K->R string ascii 16 B | Kotlin UTF-8 loop, absolute puts into direct buffer + CriticalNative | 10.2 / 10.4 | 188.8 / 196.7 | 0/0 |
| K->R string ascii 16 B | Kotlin UTF-8 loop into ByteArray + bulk put + CriticalNative | 14.1 / 14.8 | 137.9 / 141.7 | 0/0 |
| K->R string ascii 16 B | reused CharsetEncoder into direct buffer + CriticalNative | 25.7 / 26.5 | 1253.1 / 1364.3 | 56/176 |
| K->R string non-ASCII 16 chars (32 B) | GetStringUTFChars+Release (FastNative) | 108.9 / 110.6 | 116.2 / 118.1 | 0/0 |
| K->R string non-ASCII 16 chars (32 B) | GetStringCritical + native UTF-16->8 (FastNative) | 161.3 / 164.8 | 202.3 / 206.1 | 0/0 |
| K->R string non-ASCII 16 chars (32 B) | GetStringChars + native UTF-16->8 (FastNative) | 183.6 / 188.1 | 123.1 / 126.2 | 0/0 |
| K->R string non-ASCII 16 chars (32 B) | GetStringRegion + native UTF-16->8 (FastNative) | 115.0 / 116.1 | 67.5 / 68.5 | 0/0 |
| K->R string non-ASCII 16 chars (32 B) | GetStringUTFLength+GetStringUTFRegion (FastNative) | 177.6 / 181.4 | 89.0 / 90.4 | 0/0 |
| K->R string non-ASCII 16 chars (32 B) | encodeToByteArray + GetByteArrayRegion (FastNative) | 132.8 / 138.0 | 208.7 / 232.6 | 112/48 |
| K->R string non-ASCII 16 chars (32 B) | encodeToByteArray + GetPrimitiveArrayCritical (FastNative) | 173.9 / 177.4 | 343.9 / 361.0 | 112/48 |
| K->R string non-ASCII 16 chars (32 B) | encodeToByteArray + put into direct buffer + CriticalNative | 47.4 / 50.2 | 271.6 / 294.3 | 112/48 |
| K->R string non-ASCII 16 chars (32 B) | Kotlin UTF-8 loop, absolute puts into direct buffer + CriticalNative | 20.2 / 20.8 | 329.4 / 338.3 | 0/0 |
| K->R string non-ASCII 16 chars (32 B) | Kotlin UTF-8 loop into ByteArray + bulk put + CriticalNative | 25.8 / 31.3 | 151.9 / 160.2 | 0/0 |
| K->R string non-ASCII 16 chars (32 B) | reused CharsetEncoder into direct buffer + CriticalNative | 34.6 / 35.1 | 1282.7 / 1390.0 | 56/176 |
| K->R string ASCII 1 KiB | GetStringUTFChars+Release (FastNative) | 1708.1 / 1763.0 | 139.1 / 141.6 | 0/0 |
| K->R string ASCII 1 KiB | GetStringCritical + native UTF-16->8 (FastNative) | 839.9 / 846.3 | 1283.0 / 1302.1 | 0/0 |
| K->R string ASCII 1 KiB | GetStringChars + native UTF-16->8 (FastNative) | 1142.0 / 1162.8 | 1296.7 / 1325.1 | 0/0 |
| K->R string ASCII 1 KiB | GetStringRegion + native UTF-16->8 (FastNative) | 771.6 / 910.7 | 1221.3 / 1239.4 | 0/0 |
| K->R string ASCII 1 KiB | GetStringUTFLength+GetStringUTFRegion (FastNative) | 1736.2 / 1755.5 | 78.8 / 80.3 | 0/0 |
| K->R string ASCII 1 KiB | encodeToByteArray + GetByteArrayRegion (FastNative) | 154.4 / 159.2 | 891.1 / 987.5 | 1040/1040 |
| K->R string ASCII 1 KiB | encodeToByteArray + GetPrimitiveArrayCritical (FastNative) | 185.1 / 190.4 | 1026.2 / 1107.8 | 1040/1040 |
| K->R string ASCII 1 KiB | encodeToByteArray + put into direct buffer + CriticalNative | 53.0 / 54.6 | 968.5 / 1061.7 | 1040/1040 |
| K->R string ASCII 1 KiB | Kotlin UTF-8 loop, absolute puts into direct buffer + CriticalNative | 954.6 / 978.0 | 10735.7 / 10851.4 | 0/0 |
| K->R string ASCII 1 KiB | Kotlin UTF-8 loop into ByteArray + bulk put + CriticalNative | 675.6 / 701.7 | 2639.1 / 2703.6 | 0/0 |
| K->R string ASCII 1 KiB | reused CharsetEncoder into direct buffer + CriticalNative | 1035.5 / 1054.3 | 16004.0 / 18104.9 | 56/5216 |
| K->R string non-ASCII 1 KiB (512 chars) | GetStringUTFChars+Release (FastNative) | 1115.7 / 1166.0 | 1890.5 / 1951.3 | 0/0 |
| K->R string non-ASCII 1 KiB (512 chars) | GetStringCritical + native UTF-16->8 (FastNative) | 488.6 / 523.5 | 1210.4 / 1229.9 | 0/0 |
| K->R string non-ASCII 1 KiB (512 chars) | GetStringChars + native UTF-16->8 (FastNative) | 525.0 / 533.3 | 1167.0 / 1177.6 | 0/0 |
| K->R string non-ASCII 1 KiB (512 chars) | GetStringRegion + native UTF-16->8 (FastNative) | 457.9 / 460.6 | 1087.8 / 1101.5 | 0/0 |
| K->R string non-ASCII 1 KiB (512 chars) | GetStringUTFLength+GetStringUTFRegion (FastNative) | 1164.9 / 1376.2 | 1820.1 / 1863.3 | 0/0 |
| K->R string non-ASCII 1 KiB (512 chars) | encodeToByteArray + GetByteArrayRegion (FastNative) | 399.3 / 402.9 | 2565.1 / 2682.3 | 2592/1040 |
| K->R string non-ASCII 1 KiB (512 chars) | encodeToByteArray + GetPrimitiveArrayCritical (FastNative) | 431.7 / 437.1 | 2639.8 / 2768.6 | 2592/1040 |
| K->R string non-ASCII 1 KiB (512 chars) | encodeToByteArray + put into direct buffer + CriticalNative | 296.3 / 299.7 | 2611.9 / 2754.5 | 2592/1040 |
| K->R string non-ASCII 1 KiB (512 chars) | Kotlin UTF-8 loop, absolute puts into direct buffer + CriticalNative | 717.9 / 740.8 | 9807.7 / 10088.1 | 0/0 |
| K->R string non-ASCII 1 KiB (512 chars) | Kotlin UTF-8 loop into ByteArray + bulk put + CriticalNative | 574.7 / 585.2 | 1862.6 / 1924.6 | 0/0 |
| K->R string non-ASCII 1 KiB (512 chars) | reused CharsetEncoder into direct buffer + CriticalNative | 825.0 / 839.2 | 9065.3 / 10148.7 | 56/2656 |

### 4

| op | mechanism | HotSpot min/med | Quest 3 min/med | B/op (HotSpot/Quest 3) |
|---|---|---|---|---|
| R->K bytes 1 KiB | NewByteArray+SetByteArrayRegion + call | 331.3 / 346.9 | 941.9 / 1061.8 | 1040/1040 |
| R->K bytes 1 KiB | NewDirectByteBuffer (zero-copy) + call | 351.1 / 361.9 | 349.5 / 373.8 | 64/96 |
| R->K bytes 1 KiB | memcpy into existing direct buffer + call | 147.5 / 148.9 | 112.7 / 114.4 | 0/0 |
| K->R bytes 1 KiB | GetByteArrayRegion copy (FastNative) | 113.0 / 116.1 | 73.8 / 74.6 | 0/0 |
| K->R bytes 1 KiB | Get/ReleasePrimitiveArrayCritical (FastNative) | 144.4 / 149.4 | 172.6 / 176.2 | 0/0 |
| K->R bytes 1 KiB | Get/ReleaseByteArrayElements (FastNative) | 179.7 / 184.4 | 201.3 / 206.5 | 0/0 |
| K->R bytes 1 KiB | direct ByteBuffer, GetDirectBufferAddress+Capacity per call (FastNative) | 107.5 / 115.3 | 80.7 / 81.6 | 0/0 |
| K->R bytes 1 KiB | bytes already in shared direct buffer, CriticalNative(len) | 2.9 / 3.3 | 2.6 / 2.6 | 0/0 |
| K->R bytes 1 KiB | ByteArray bulk put into shared direct buffer + CriticalNative | 17.8 / 22.7 | 120.0 / 121.7 | 0/0 |
| R->K bytes 64 KiB | NewByteArray+SetByteArrayRegion + call | 2315.2 / 2512.1 | 38257.4 / 51657.3 | 65552/69632 |
| R->K bytes 64 KiB | NewDirectByteBuffer (zero-copy) + call | 348.4 / 366.4 | 350.9 / 365.8 | 64/96 |
| R->K bytes 64 KiB | memcpy into existing direct buffer + call | 1262.8 / 1373.6 | 2538.8 / 2588.5 | 0/0 |
| K->R bytes 64 KiB | GetByteArrayRegion copy (FastNative) | 1257.3 / 1394.3 | 2467.2 / 2495.7 | 0/0 |
| K->R bytes 64 KiB | Get/ReleasePrimitiveArrayCritical (FastNative) | 144.5 / 148.6 | 136.9 / 139.9 | 0/0 |
| K->R bytes 64 KiB | Get/ReleaseByteArrayElements (FastNative) | 1325.1 / 1460.2 | 146.4 / 148.6 | 0/0 |
| K->R bytes 64 KiB | direct ByteBuffer, GetDirectBufferAddress+Capacity per call (FastNative) | 106.6 / 111.9 | 80.5 / 81.5 | 0/0 |
| K->R bytes 64 KiB | bytes already in shared direct buffer, CriticalNative(len) | 2.9 / 3.6 | 2.6 / 2.6 | 0/0 |
| K->R bytes 64 KiB | ByteArray bulk put into shared direct buffer + CriticalNative | 989.3 / 1140.6 | 2525.2 / 2567.9 | 0/0 |

### 5

| op | mechanism | HotSpot min/med | Quest 3 min/med | B/op (HotSpot/Quest 3) |
|---|---|---|---|---|
| R->K scalar record | NewObjectA (cached ctor) + call, Kotlin reads fields | 376.9 / 392.9 | 382.8 / 403.0 | 40/40 |
| R->K scalar record | flattened JNI args, no object | 165.2 / 188.7 | 149.2 / 153.6 | 0/0 |
| R->K scalar record | flattened JNI args + Kotlin constructs S | 169.2 / 170.3 | 200.5 / 212.5 | 40/40 |
| R->K scalar record | direct buffer, Kotlin reads fields (no object) | 134.1 / 140.5 | 155.3 / 156.8 | 0/0 |
| R->K scalar record | direct buffer + Kotlin constructs S | 137.6 / 148.8 | 188.8 / 200.4 | 40/40 |
| K->R scalar record | object, 10x Get<T>Field cached ids (FastNative) | 28.7 / 35.3 | 112.9 / 115.0 | 0/0 |
| K->R scalar record | flattened args, external fun | 27.4 / 28.2 | 37.4 / 39.6 | 0/0 |
| K->R scalar record | flattened args, @FastNative | 28.0 / 28.4 | 17.3 / 17.9 | 0/0 |
| K->R scalar record | flattened args, @CriticalNative | 27.7 / 29.2 | 6.9 / 7.1 | 0/0 |
| K->R scalar record | Kotlin writes direct buffer + @CriticalNative | 6.0 / 6.2 | 91.7 / 92.9 | 0/0 |
| R->K mixed record | objects: NewStringUTF x4, ArrayList, Double.valueOf, NewObjectA | 1726.7 / 1818.3 | 1786.5 / 1837.3 | 312/224 |
| R->K mixed record | flattened: jstring + String[] + prims, Kotlin builds M | 997.9 / 1067.4 | 1144.5 / 1206.7 | 336/200 |
| R->K mixed record | direct buffer (len-prefixed UTF-8), Kotlin decodes M | 280.4 / 284.7 | 984.7 / 1020.3 | 344/224 |
| K->R mixed record | object: GetObjectField, List.size/get, UTF region (FastNative) | 1680.4 / 1724.2 | 847.4 / 870.2 | 0/0 |
| K->R mixed record | flattened: tags.toTypedArray() + jstrings (FastNative) | 1014.2 / 1026.2 | 404.2 / 420.0 | 32/40 |
| K->R mixed record | Kotlin encodes into direct buffer + @CriticalNative | 45.9 / 46.0 | 665.0 / 679.1 | 0/16 |
| R->K list of 100 scalar records | NewObjectArray + 100x NewObjectA/SetObjectArrayElement, Kotlin asList | 29698.2 / 30816.4 | 37319.6 / 38485.4 | 4440/4432 |
| R->K list of 100 scalar records | ArrayList + 100x NewObjectA/add | 38784.7 / 40163.3 | 47513.9 / 49876.0 | 4440/4472 |
| R->K list of 100 scalar records | direct buffer, Kotlin builds List<S> (100 objects) | 1215.5 / 1255.7 | 14215.7 / 15027.9 | 4440/4472 |
| R->K list of 100 scalar records | direct buffer, Kotlin reads fields (no objects) | 420.0 / 424.9 | 8910.4 / 9096.6 | 0/0 |
| K->R list of 100 scalar records | List: size/get + 10x Get<T>Field each (FastNative) | 22145.3 / 22668.4 | 23774.2 / 24207.0 | 0/0 |
| K->R list of 100 scalar records | Array<S>: GetObjectArrayElement + fields (FastNative) | 12756.6 / 13029.1 | 13934.4 / 14131.8 | 0/0 |
| K->R list of 100 scalar records | Kotlin writes 100x32 B into direct buffer + @CriticalNative | 326.5 / 327.2 | 9373.5 / 9495.6 | 0/0 |

### 6

| op | mechanism | HotSpot min/med | Quest 3 min/med | B/op (HotSpot/Quest 3) |
|---|---|---|---|---|
| K->R closure (Int)->Int | static external fun(handle, x) | 2.9 / 3.3 | 32.3 / 32.9 | 0/0 |
| K->R closure (Int)->Int | static @FastNative(handle, x) | 2.9 / 3.0 | 10.6 / 10.8 | 0/0 |
| K->R closure (Int)->Int | static @CriticalNative(handle, x) | 2.9 / 3.0 | 2.5 / 2.5 | 0/0 |
| K->R closure (Int)->Int | fun interface -> @CriticalNative(handle, x) | 3.1 / 3.1 | 2.5 / 2.5 | 0/0 |
| K->R closure (Int)->Int | fun interface -> external fun(handle, x) | 3.1 / 3.1 | 32.1 / 32.8 | 0/0 |
| K->R closure (Int)->Int | pass object: instance external, GetLongField(handle) | 5.6 / 5.7 | 76.6 / 78.7 | 0/0 |
| K->R closure (Int)->Int | pass object: instance @FastNative, GetLongField(handle) | 5.6 / 5.7 | 24.8 / 25.4 | 0/0 |
| K->R closure (Int)->Int | boxed Function1<Int,Int> -> @CriticalNative (ref) | 3.3 / 3.3 | 27.4 / 31.6 | 0/32 |
| K->R closure (S)->Boolean | fun interface -> @CriticalNative(handle, 10 prims) | 30.2 / 30.8 | 17.0 / 17.4 | 0/0 |
| K->R closure (S)->Boolean | fun interface -> @FastNative(handle, S), 10x Get<T>Field | 29.0 / 32.1 | 118.2 / 120.5 | 0/0 |
| K->R closure (S)->Boolean | fun interface -> write direct buffer + @CriticalNative(handle) | 6.4 / 6.7 | 91.5 / 93.2 | 0/0 |

### 7

| op | mechanism | HotSpot min/med | Quest 3 min/med | B/op (HotSpot/Quest 3) |
|---|---|---|---|---|
| async start + await | plain callback, no coroutine (sync floor) | 135.3 / 137.8 | 96.0 / 97.2 | 0/0 |
| async start + await | stdlib startCoroutine, completes without suspending | 144.7 / 156.2 | 219.3 / 246.8 | 72/96 |
| async start + await | kotlinx launch(Dispatchers.Unconfined), no suspension | 175.8 / 177.1 | 1122.2 / 1212.6 | 136/176 |
| async start + await | stdlib coroutine suspends, resumed by parked Kotlin thread; Rust futex-waits | 7310.9 / 9424.7 | 16170.6 / 18205.5 | 112/96 |
| async start + await | kotlinx launch(Dispatchers.Default); Rust futex-waits | 8275.4 / 9402.3 | 25847.4 / 28446.2 | 176/176 |
| async start + await | no coroutine: unpark Kotlin worker, it calls back; Rust futex-waits | 4614.2 / 5800.3 | 14878.6 / 16001.4 | 0/0 |
| async start + await | no coroutine: unpark Kotlin worker; Rust spins | 2903.6 / 4247.4 | 885.2 / 944.5 | 0/0 |
| async start + await | native-only ping-pong round trip, futex (2 wakes) | 3227.6 / 4727.2 | 13752.3 / 15142.3 | 0/0 |
| async start + await | native-only ping-pong round trip, spinning | 85.1 / 143.3 | 232.3 / 246.3 | 0/0 |

### 8

| op | mechanism | HotSpot min/med | Quest 3 min/med | B/op (HotSpot/Quest 3) |
|---|---|---|---|---|
| event K->R (Int, Double) | external fun(handle, a, b) | 3.1 / 3.1 | 32.6 / 33.6 | 0/0 |
| event K->R (Int, Double) | @FastNative(handle, a, b) | 3.1 / 3.3 | 10.8 / 11.0 | 0/0 |
| event K->R (Int, Double) | @CriticalNative(handle, a, b) | 3.1 / 3.3 | 3.1 / 3.1 | 0/0 |
| event K->R (Int, Double) | putInt/putDouble into direct buffer + @CriticalNative(handle, len) | 3.8 / 4.6 | 20.0 / 20.2 | 0/0 |
| event K->R 16 B ASCII string | @FastNative(handle, String), GetStringUTFRegion | 113.5 / 118.7 | 36.5 / 37.4 | 0/0 |
| event K->R 16 B ASCII string | Kotlin UTF-8 loop into direct buffer + @CriticalNative | 18.9 / 19.4 | 195.1 / 199.9 | 0/0 |

### 9

| op | mechanism | HotSpot min/med | Quest 3 min/med | B/op (HotSpot/Quest 3) |
|---|---|---|---|---|
| ref pair, 1 thread | NewGlobalRef + DeleteGlobalRef | 129.2 / 134.5 | 157.4 / 159.8 | 0/0 |
| ref pair, 1 thread | NewLocalRef + DeleteLocalRef | 94.3 / 95.5 | 91.2 / 92.1 | 0/0 |
| ref pair, 1 thread | NewWeakGlobalRef + DeleteWeakGlobalRef | 133.3 / 137.9 | 150.6 / 152.7 | 0/0 |
| ref pair, 1 thread | NewLocalRef(weak) + DeleteLocalRef (upgrade) | 95.9 / 97.7 | 91.2 / 92.8 | 0/0 |
| ref pair, 4 threads at once (per-thread ns/op) | NewGlobalRef + DeleteGlobalRef | 632.7 / 786.1 | 2282.3 / 2834.2 | 0/0 |
| ref pair, 4 threads at once (per-thread ns/op) | NewLocalRef + DeleteLocalRef | 105.5 / 125.6 | 97.8 / 105.0 | 0/0 |
| ref pair, 4 threads at once (per-thread ns/op) | NewWeakGlobalRef + DeleteWeakGlobalRef | 1312.4 / 1430.0 | 1862.3 / 2539.2 | 0/0 |
| ref pair, 4 threads at once (per-thread ns/op) | NewLocalRef(weak) + DeleteLocalRef (upgrade) | 105.4 / 138.7 | 109.9 / 120.4 | 0/0 |

### 10

| op | mechanism | HotSpot min/med | Quest 3 min/med | B/op (HotSpot/Quest 3) |
|---|---|---|---|---|
| Kotlin int field | ByteBuffer putInt+getInt absolute (native order) | 0.5 / 0.5 | 17.9 / 18.0 | 0/0 |
| Kotlin int field | ByteBuffer getInt absolute | 0.6 / 0.7 | 9.4 / 9.5 | 0/0 |
| Kotlin int field | ByteBuffer putInt absolute | 0.4 / 0.5 | 9.3 / 9.4 | 0/0 |
| Kotlin int field | VarHandle (byteBufferView) set+get | 0.6 / 0.6 |  | 0/- |
| Kotlin int field | VarHandle setRelease+getAcquire | 4.9 / 5.1 |  | 0/- |
| Kotlin int field | Unsafe putInt(addr)+getInt(addr) | 0.4 / 0.4 | 21.9 / 22.0 | 0/0 |
| Rust int field | volatile pointer read | 0.3 / 0.3 | 0.6 / 0.6 | 0/0 |
| Rust int field | atomic acquire load | 0.6 / 0.6 | 1.2 / 1.2 | 0/0 |
| Rust buffer address | GetDirectBufferAddress (env in hand) | 51.8 / 54.6 | 40.9 / 41.6 | 0/0 |
| Rust buffer address | GetDirectBufferCapacity (env in hand) | 51.3 / 52.3 | 66.9 / 68.2 | 0/0 |

### 3a

| op | mechanism | HotSpot min/med | Quest 3 min/med | B/op (HotSpot/Quest 3) |
|---|---|---|---|---|
| R->K string ascii 16 B | memcpy into pinned byte[] + Kotlin String(bytes,UTF_8) [ART hidden API] |  | 283.3 / 296.0 | -/32 |
| R->K string ascii 16 B | memcpy into pinned byte[] + Kotlin String(bytes,ISO_8859_1) [ART hidden API] |  | 172.2 / 192.6 | -/32 |
| R->K string non-ASCII 16 chars (32 B) | memcpy into pinned byte[] + Kotlin String(bytes,UTF_8) [ART hidden API] |  | 344.5 / 358.6 | -/48 |
| R->K string ASCII 1 KiB | memcpy into pinned byte[] + Kotlin String(bytes,UTF_8) [ART hidden API] |  | 4747.2 / 5097.8 | -/1040 |
| R->K string ASCII 1 KiB | memcpy into pinned byte[] + Kotlin String(bytes,ISO_8859_1) [ART hidden API] |  | 1824.3 / 1909.5 | -/1040 |
| R->K string non-ASCII 1 KiB (512 chars) | memcpy into pinned byte[] + Kotlin String(bytes,UTF_8) [ART hidden API] |  | 3864.2 / 4184.1 | -/1040 |

### 3b

| op | mechanism | HotSpot min/med | Quest 3 min/med | B/op (HotSpot/Quest 3) |
|---|---|---|---|---|
| K->R string ascii 16 B | Kotlin UTF-8 loop into pinned byte[] + CriticalNative [ART hidden API] |  | 44.9 / 45.4 | -/0 |
| K->R string non-ASCII 16 chars (32 B) | Kotlin UTF-8 loop into pinned byte[] + CriticalNative [ART hidden API] |  | 58.7 / 59.4 | -/0 |
| K->R string ASCII 1 KiB | Kotlin UTF-8 loop into pinned byte[] + CriticalNative [ART hidden API] |  | 2536.7 / 2564.0 | -/0 |
| K->R string non-ASCII 1 KiB (512 chars) | Kotlin UTF-8 loop into pinned byte[] + CriticalNative [ART hidden API] |  | 1716.7 / 1738.2 | -/0 |

### 5

| op | mechanism | HotSpot min/med | Quest 3 min/med | B/op (HotSpot/Quest 3) |
|---|---|---|---|---|
| K->R scalar record | Kotlin writes pinned int[] + @CriticalNative [ART hidden API] |  | 10.2 / 10.8 | -/0 |
| R->K mixed record | pinned byte[] (len-prefixed UTF-8), Kotlin decodes M [ART hidden API] |  | 845.7 / 897.6 | -/224 |

### 10

| op | mechanism | HotSpot min/med | Quest 3 min/med | B/op (HotSpot/Quest 3) |
|---|---|---|---|---|
| Kotlin int field | pinned int[] set+get [ART hidden API] |  | 2.5 / 2.5 | -/0 |
| Rust int field | volatile read of pinned int[] |  | 0.6 / 0.6 | -/0 |
