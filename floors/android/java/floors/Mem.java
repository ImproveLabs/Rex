package floors;

import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.lang.reflect.Field;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

// Java, not Kotlin, so the VarHandle calls get the exact (ByteBuffer,int)int descriptor.
public final class Mem {
  static final VarHandle VH = vh();
  static final sun.misc.Unsafe U = unsafe();

  static VarHandle vh() {
    try { return MethodHandles.byteBufferViewVarHandle(int[].class, ByteOrder.nativeOrder()); } catch (Throwable t) { return null; }
  }
  static sun.misc.Unsafe unsafe() {
    for (String f : new String[] {"theUnsafe", "THE_ONE"}) {
      try { Field x = sun.misc.Unsafe.class.getDeclaredField(f); x.setAccessible(true); return (sun.misc.Unsafe) x.get(null); } catch (Throwable t) { }
    }
    return null;
  }
  public static boolean hasVh() { return VH != null; }
  public static boolean hasUnsafe() { return U != null; }
  public static int vhGet(ByteBuffer b, int off) { return (int) VH.get(b, off); }
  public static void vhSet(ByteBuffer b, int off, int v) { VH.set(b, off, v); }
  public static int vhGetAcquire(ByteBuffer b, int off) { return (int) VH.getAcquire(b, off); }
  public static void vhSetRelease(ByteBuffer b, int off, int v) { VH.setRelease(b, off, v); }
  public static int uGet(long a) { return U.getInt(a); }
  public static void uPut(long a, int v) { U.putInt(a, v); }
}
