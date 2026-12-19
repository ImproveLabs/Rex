package floors.jmh;

import floors.*;
import org.openjdk.jmh.annotations.*;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.CharBuffer;
import java.nio.charset.CharsetEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.TimeUnit;

/**
 * HotSpot JVM floor benchmarks ported to JMH (run with `-prof gc` for exact B/op allocations).
 * Every case and mechanism from `floors/android/kotlin/Main.kt` is preserved.
 */
@BenchmarkMode(Mode.AverageTime)
@OutputTimeUnit(TimeUnit.NANOSECONDS)
@Warmup(iterations = 2, time = 250, timeUnit = TimeUnit.MILLISECONDS)
@Measurement(iterations = 4, time = 250, timeUnit = TimeUnit.MILLISECONDS)
@Fork(3)
public class FloorsJmh {

    private static volatile boolean loaded = false;

    static synchronized void ensureInit() {
        if (!loaded) {
            String lib = System.getProperty("floors.lib");
            if (lib == null || lib.isEmpty()) {
                throw new IllegalStateException("-Dfloors.lib=<path to libfloors> required");
            }
            System.load(lib);
            T.TB = N.init(new Adder()).order(ByteOrder.nativeOrder());
            loaded = true;
        }
    }

    static String cyr(int n) {
        StringBuilder sb = new StringBuilder(n);
        for (int i = 0; i < n; i++) sb.append((char) (0x430 + (i % 32)));
        return sb.toString();
    }

    static String ascii1k() {
        StringBuilder sb = new StringBuilder(1024);
        for (int i = 0; i < 1024; i++) sb.append((char) ('a' + (i % 26)));
        return sb.toString();
    }

    static final String[] STR = new String[]{
        "abcdefghijklmnop",
        cyr(16),
        ascii1k(),
        cyr(512)
    };

    // ---- Shared benchmark state ----

    @State(Scope.Benchmark)
    public static class BaseState {
        ByteBuffer tb;
        long handle;
        long tbAddr;
        S[] ss;
        M[] ms;
        ArrayList<S> list100;
        S[] arr100;
        IntFn f1, f2, f3, f4;
        kotlin.jvm.functions.Function1<Integer, Integer> boxedFn;
        RecFn r1, r2, r3;
        CharsetEncoder enc;
        ByteArrayPair bytes1k, bytes64k;
        int idx;

        static final class ByteArrayPair {
            final byte[] arr;
            final ByteBuffer dbb;
            ByteArrayPair(int size) {
                arr = new byte[size];
                for (int i = 0; i < size; i++) arr[i] = (byte) i;
                dbb = ByteBuffer.allocateDirect(size);
            }
        }

        @Setup(Level.Trial)
        public void setup() {
            ensureInit();
            tb = T.TB;
            handle = N.closureHandle();
            tbAddr = N.tbAddress();
            ss = new S[16];
            for (int k = 0; k < 16; k++) {
                ss[k] = new S(k, ((long) k) << 20, true, false, true, false, true, (k & 1) == 1, 7, k + 3);
            }
            ms = new M[16];
            List<String> tags = Arrays.asList("tag-one!", "tag-two!", "tag-3333");
            for (int k = 0; k < 16; k++) {
                ms[k] = new M("abcdefghijklmnop", tags, true, 2.5 + k);
            }
            list100 = new ArrayList<>(100);
            for (int k = 0; k < 100; k++) {
                list100.add(new S(k, ((long) k) << 20, true, false, true, false, true, (k & 1) == 1, 7, k + 3));
            }
            arr100 = list100.toArray(new S[0]);
            f1 = new RustIntFn(handle);
            f2 = new RustIntFnPlain(handle);
            f3 = new RustIntFnObj(handle);
            f4 = new RustIntFnObjFast(handle);
            final long h = handle;
            boxedFn = (Integer v) -> N.cIntCrit(h, v);
            r1 = new RecCrit(handle);
            r2 = new RecObjFast(handle);
            r3 = new RecBuf(handle);
            enc = StandardCharsets.UTF_8.newEncoder();
            bytes1k = new ByteArrayPair(1024);
            bytes64k = new ByteArrayPair(65536);
        }
    }

    // ============================================================================================
    // Group 1: Rust -> Kotlin sync call (native loop of 1000 ops)
    // ============================================================================================
    @State(Scope.Benchmark)
    public static class G01CallR2K extends BaseState {
        @Param({"0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12"})
        public int mode;

        @Benchmark
        @OperationsPerInvocation(1000)
        public long callR2K() {
            return N.loopCall(1000, mode);
        }
    }

    // ============================================================================================
    // Group 2: Kotlin -> Rust sync call
    // ============================================================================================
    public static class G02CallK2R extends BaseState {
        @Benchmark public int k2rExternal() { return N.add(idx++, 1); }
        @Benchmark public int k2rFastNative() { return N.addFast(idx++, 1); }
        @Benchmark public int k2rCriticalNative() { return N.addCrit(idx++, 1); }
    }

    // ============================================================================================
    // Group 3a: Strings Rust -> Kotlin
    // ============================================================================================
    @State(Scope.Benchmark)
    public static class G03aStringsR2K extends BaseState {
        @Param({"0", "1", "2", "3"})
        public int which;

        @Param({"0", "1", "2", "4", "5", "6"})
        public int mode;

        @Benchmark
        @OperationsPerInvocation(200)
        public long strR2K() {
            return N.strToK(200, which, mode);
        }
    }

    @State(Scope.Benchmark)
    public static class G03aStringsR2KLatin1 extends BaseState {
        @Param({"0", "2"})
        public int which;

        @Benchmark
        @OperationsPerInvocation(200)
        public long strR2KLatin1() {
            return N.strToK(200, which, 3);
        }
    }

    // ============================================================================================
    // Group 3b: Strings Kotlin -> Rust
    // ============================================================================================
    @State(Scope.Benchmark)
    public static class G03bStringsK2R extends BaseState {
        @Param({"0", "1", "2", "3"})
        public int which;

        String s;

        @Setup(Level.Trial)
        public void setupStr() {
            s = STR[which];
        }

        @Benchmark public int utfChars() { return N.sUtfChars(s); }
        @Benchmark public int critical() { return N.sCritical(s); }
        @Benchmark public int chars() { return N.sChars(s); }
        @Benchmark public int region() { return N.sRegion(s); }
        @Benchmark public int utfRegion() { return N.sUtfRegion(s); }
        @Benchmark public int encodeArrayRegion() { return N.bRegion(s.getBytes(StandardCharsets.UTF_8)); }
        @Benchmark public int encodeArrayCritical() { return N.bCritical(s.getBytes(StandardCharsets.UTF_8)); }
        @Benchmark public int encodeDirectBufCritical() {
            byte[] b = s.getBytes(StandardCharsets.UTF_8);
            tb.position(0);
            tb.put(b);
            return N.tbTake(b.length);
        }
        @Benchmark public int kotlinUtf8DirectBufCritical() {
            return N.tbTake(ModelKt.encodeInto(s, tb, 0));
        }
        @Benchmark public int kotlinUtf8ArrayBulkCritical() {
            byte[] a = T.scratch;
            int m = ModelKt.encodeInto(s, a, 0);
            tb.position(0);
            tb.put(a, 0, m);
            return N.tbTake(m);
        }
        @Benchmark public int charsetEncoderDirectBufCritical() {
            enc.reset();
            tb.clear();
            tb.limit(3 * s.length() + 8);
            enc.encode(CharBuffer.wrap(s), tb, true);
            int pos = tb.position();
            tb.clear();
            return N.tbTake(pos);
        }
    }

    // ============================================================================================
    // Group 4: Bytes (1 KiB and 64 KiB)
    // ============================================================================================
    @State(Scope.Benchmark)
    public static class G04Bytes extends BaseState {
        @Param({"1024", "65536"})
        public int size;

        byte[] arr;
        ByteBuffer dbb;

        @Setup(Level.Trial)
        public void setupBytes() {
            ByteArrayPair p = (size == 1024) ? bytes1k : bytes64k;
            arr = p.arr;
            dbb = p.dbb;
        }

        @Benchmark @OperationsPerInvocation(50) public long r2kByteArrayRegion() { return N.bytesToK(50, size, 0); }
        @Benchmark @OperationsPerInvocation(50) public long r2kNewDirectByteBuffer() { return N.bytesToK(50, size, 1); }
        @Benchmark @OperationsPerInvocation(50) public long r2kSharedDirectBuf() { return N.bytesToK(50, size, 2); }

        @Benchmark public int k2rGetByteArrayRegion() { return N.bRegion(arr); }
        @Benchmark public int k2rGetPrimitiveArrayCritical() { return N.bCritical(arr); }
        @Benchmark public int k2rGetByteArrayElements() { return N.bElements(arr); }
        @Benchmark public int k2rDirectBufAddrCap() { return N.dbbAddr(dbb); }
        @Benchmark public int k2rSharedDirectBufCritical() { return N.tbTake(size); }
        @Benchmark public int k2rArrayPutDirectBufCritical() {
            tb.position(0);
            tb.put(arr);
            return N.tbTake(size);
        }
    }

    // ============================================================================================
    // Group 5: Records
    // ============================================================================================
    public static class G05Records extends BaseState {
        @Benchmark @OperationsPerInvocation(200) public long scalarR2KNewObject() { return N.sToK(200, 0); }
        @Benchmark @OperationsPerInvocation(200) public long scalarR2KFlattenedArgs() { return N.sToK(200, 1); }
        @Benchmark @OperationsPerInvocation(200) public long scalarR2KFlattenedBuild() { return N.sToK(200, 2); }
        @Benchmark @OperationsPerInvocation(200) public long scalarR2KDirectBuf() { return N.sToK(200, 3); }
        @Benchmark @OperationsPerInvocation(200) public long scalarR2KDirectBufBuild() { return N.sToK(200, 4); }

        @Benchmark public int scalarK2RObjectGetFields() { return N.sObjFromK(ss[(idx++) & 15]); }
        @Benchmark public int scalarK2RFlattenedExternal() {
            S s = ss[(idx++) & 15];
            return N.sFlat(s.getA(), s.getB(), s.getC(), s.getD(), s.getE(), s.getF(), s.getG(), s.getH(), s.getI(), s.getJ());
        }
        @Benchmark public int scalarK2RFlattenedFastNative() {
            S s = ss[(idx++) & 15];
            return N.sFlatFast(s.getA(), s.getB(), s.getC(), s.getD(), s.getE(), s.getF(), s.getG(), s.getH(), s.getI(), s.getJ());
        }
        @Benchmark public int scalarK2RFlattenedCriticalNative() {
            S s = ss[(idx++) & 15];
            return N.sFlatCrit(s.getA(), s.getB(), s.getC(), s.getD(), s.getE(), s.getF(), s.getG(), s.getH(), s.getI(), s.getJ());
        }
        @Benchmark public int scalarK2RDirectBufCritical() {
            ModelKt.writeS(tb, 0, ss[(idx++) & 15]);
            return N.sBufCrit();
        }

        @Benchmark @OperationsPerInvocation(100) public long mixedR2KObjects() { return N.mToK(100, 0); }
        @Benchmark @OperationsPerInvocation(100) public long mixedR2KFlattenedArgs() { return N.mToK(100, 1); }
        @Benchmark @OperationsPerInvocation(100) public long mixedR2KDirectBuf() { return N.mToK(100, 2); }

        @Benchmark public int mixedK2RObjectGetFields() { return N.mObjFromK(ms[(idx++) & 15]); }
        @Benchmark public int mixedK2RFlattenedArgs() {
            M m = ms[(idx++) & 15];
            Double sc = m.getScore();
            return N.mFlatFromK(m.getName(), m.getTags().toArray(new String[0]), m.getFlag(), sc != null, sc != null ? sc : 0.0);
        }
        @Benchmark public int mixedK2RDirectBufCritical() {
            M m = ms[(idx++) & 15];
            int p = 0;
            int ln = ModelKt.encodeInto(m.getName(), tb, p + 4);
            tb.putInt(p, ln);
            p += 4 + ln;
            List<String> tags = m.getTags();
            tb.putInt(p, tags.size());
            p += 4;
            for (int k = 0; k < tags.size(); k++) {
                int lt = ModelKt.encodeInto(tags.get(k), tb, p + 4);
                tb.putInt(p, lt);
                p += 4 + lt;
            }
            tb.put(p++, (byte) (m.getFlag() ? 1 : 0));
            Double sc = m.getScore();
            tb.put(p++, (byte) (sc != null ? 1 : 0));
            if (sc != null) {
                tb.putDouble(p, sc);
                p += 8;
            }
            return N.mBufCrit(p);
        }

        @Benchmark @OperationsPerInvocation(20) public long list100R2KObjectArray() { return N.sListToK(20, 0); }
        @Benchmark @OperationsPerInvocation(20) public long list100R2KArrayList() { return N.sListToK(20, 1); }
        @Benchmark @OperationsPerInvocation(20) public long list100R2KDirectBufBuild() { return N.sListToK(20, 2); }
        @Benchmark @OperationsPerInvocation(20) public long list100R2KDirectBufNoObj() { return N.sListToK(20, 3); }

        @Benchmark public int list100K2RListGetFields() { return N.sListFromK(list100); }
        @Benchmark public int list100K2RArrayGetFields() { return N.sArrFromK(arr100); }
        @Benchmark public int list100K2RDirectBufCritical() {
            for (int k = 0; k < 100; k++) ModelKt.writeS(tb, 32 * k, list100.get(k));
            return N.sListBufCrit(100);
        }
    }

    // ============================================================================================
    // Group 6: Closures Kotlin -> Rust
    // ============================================================================================
    public static class G06Closures extends BaseState {
        @Benchmark public int intStaticExternal() { return N.cInt(handle, idx++); }
        @Benchmark public int intStaticFastNative() { return N.cIntFast(handle, idx++); }
        @Benchmark public int intStaticCriticalNative() { return N.cIntCrit(handle, idx++); }
        @Benchmark public int intFunInterfaceCritical() { return f1.invoke(idx++); }
        @Benchmark public int intFunInterfaceExternal() { return f2.invoke(idx++); }
        @Benchmark public int intInstanceExternal() { return f3.invoke(idx++); }
        @Benchmark public int intInstanceFastNative() { return f4.invoke(idx++); }
        @Benchmark public int intBoxedLambdaCritical() { return boxedFn.invoke((idx++) + 1000); }

        @Benchmark public boolean recFunInterfaceCriticalPrims() { return r1.invoke(ss[(idx++) & 15]); }
        @Benchmark public boolean recFunInterfaceFastObject() { return r2.invoke(ss[(idx++) & 15]); }
        @Benchmark public boolean recFunInterfaceDirectBufCritical() { return r3.invoke(ss[(idx++) & 15]); }
    }

    // ============================================================================================
    // Group 7: Async
    // ============================================================================================
    public static class G07Async extends BaseState {
        @Benchmark @OperationsPerInvocation(200) public long noSuspendPlainCallback() { return N.asyncLoop(200, 0); }
        @Benchmark @OperationsPerInvocation(200) public long noSuspendStdlibStartCoroutine() { return N.asyncLoop(200, 1); }
        @Benchmark @OperationsPerInvocation(200) public long noSuspendKotlinxUnconfined() { return N.asyncLoop(200, 2); }
        @Benchmark @OperationsPerInvocation(20) public long suspendStdlibParkedFutex() { return N.asyncLoop(20, 3); }
        @Benchmark @OperationsPerInvocation(20) public long suspendKotlinxDefaultFutex() { return N.asyncLoop(20, 4); }
        @Benchmark @OperationsPerInvocation(20) public long suspendWorkerParkFutex() { return N.asyncLoop(20, 5); }
        @Benchmark @OperationsPerInvocation(50) public long suspendWorkerParkSpin() { return N.asyncLoop(50, 6); }
        @Benchmark @OperationsPerInvocation(1000) public long wakeNativePingPongFutex() { return N.asyncLoop(1000, 7); }
        @Benchmark @OperationsPerInvocation(2000) public long wakeNativePingPongSpin() { return N.asyncLoop(2000, 8); }
    }

    // ============================================================================================
    // Group 8: Events Kotlin -> Rust
    // ============================================================================================
    public static class G08Events extends BaseState {
        @Benchmark public void smallExternal() { N.emit(handle, idx++, 0.5); }
        @Benchmark public void smallFastNative() { N.emitFast(handle, idx++, 0.5); }
        @Benchmark public void smallCriticalNative() { N.emitCrit(handle, idx++, 0.5); }
        @Benchmark public void smallDirectBufCritical() {
            tb.putInt(0, idx++);
            tb.putDouble(4, 0.5);
            N.emitBufCrit(handle, 12);
        }
        @Benchmark public void string16FastNativeUtfRegion() { N.emitStrFast(handle, STR[0]); }
        @Benchmark public void string16DirectBufCritical() {
            N.emitBufCrit(handle, ModelKt.encodeInto(STR[0], tb, 0));
        }
    }

    // ============================================================================================
    // Group 9: References (SharedRef)
    // ============================================================================================
    @State(Scope.Benchmark)
    public static class G09Refs extends BaseState {
        @Param({"0", "1", "2", "3"})
        public int mode;

        @Benchmark
        @OperationsPerInvocation(1000)
        public long refPair1t() {
            return N.refLoop(1000, mode);
        }

        @Benchmark
        @OperationsPerInvocation(20000)
        public long refPair4t() {
            return N.refParallel(20000, mode, 4);
        }
    }

    // ============================================================================================
    // Group 10: Shared memory / buffers
    // ============================================================================================
    public static class G10Buffer extends BaseState {
        @Benchmark public int fieldByteBufferPutGet() {
            int i = idx++;
            int o = 64 + ((i & 15) << 2);
            tb.putInt(o, i);
            return tb.getInt(o);
        }
        @Benchmark public int fieldByteBufferGet() {
            return tb.getInt(64 + (((idx++) & 15) << 2));
        }
        @Benchmark public void fieldByteBufferPut() {
            int i = idx++;
            tb.putInt(64 + ((i & 15) << 2), i);
        }
        @Benchmark public int fieldVarHandleSetGet() {
            int i = idx++;
            int o = 64 + ((i & 15) << 2);
            Mem.vhSet(tb, o, i);
            return Mem.vhGet(tb, o);
        }
        @Benchmark public int fieldVarHandleAcqRel() {
            int i = idx++;
            int o = 64 + ((i & 15) << 2);
            Mem.vhSetRelease(tb, o, i);
            return Mem.vhGetAcquire(tb, o);
        }
        @Benchmark public int fieldUnsafePutGet() {
            int i = idx++;
            long a = tbAddr + 64 + ((i & 15) << 2);
            Mem.uPut(a, i);
            return Mem.uGet(a);
        }
        @Benchmark @OperationsPerInvocation(1000) public long rustVolatilePtr() { return N.ptrLoop(1000, 0, tb); }
        @Benchmark @OperationsPerInvocation(1000) public long rustAtomicAcquire() { return N.ptrLoop(1000, 1, tb); }
        @Benchmark @OperationsPerInvocation(1000) public long addressGetDirectBufferAddress() { return N.ptrLoop(1000, 2, tb); }
        @Benchmark @OperationsPerInvocation(1000) public long addressGetDirectBufferCapacity() { return N.ptrLoop(1000, 3, tb); }
    }
}
