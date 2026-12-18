//! Buffers in a mock build: it links no Swift and so no RexcCoreC, and allocates, shares, views and frees buffers
//! itself, with the same rules as the real blocks.
use rexc::apple::RexcBuf;
use rexc::rexc_buffer::RegionExt;
use rexc::{Decode, Encode, Reader, RexcBuffer, Writer};

rexc::rexc_buffer::layout! {
    pub struct Sample(SampleView) = 16 {
        seq: u32 = 0,
        value: f64 = 8,
    }

    pub struct Other(OtherView) = 16 {
        seq: u64 = 0,
        value: f64 = 8,
    }
}

extern "C" {
    fn malloc(size: usize) -> *mut u8;
}

#[test]
fn a_mock_build_allocates_shares_views_and_frees_buffers() {
    let live = RexcBuffer::live_blocks();
    let buffer = RexcBuffer::allocate(64).unwrap();
    assert_eq!(RexcBuffer::live_blocks(), live + 1);
    assert_eq!(rexc::rexc_buffer::Region::len(&buffer), 64);
    assert_eq!(rexc::rexc_buffer::Region::as_ptr(&buffer) as usize % 64, 0, "64-aligned");
    assert_eq!(buffer.holders(), 1);

    // A view writes the memory every reference sees.
    let view = buffer.view::<Sample>().unwrap();
    view.seq().set(7);
    view.value().set(2.5);
    let other = buffer.clone();
    assert_eq!(buffer.holders(), 2);
    assert_eq!(other.view::<Sample>().unwrap().value().get(), 2.5);
    drop(other);
    assert_eq!(buffer.holders(), 1);

    // It crosses as its block with one reference, which the receiver adopts.
    let mut writer = Writer::new();
    buffer.encode(&mut writer);
    assert_eq!(buffer.holders(), 2);
    let bytes = writer.into_bytes();
    let received = RexcBuffer::decode(&mut Reader::new(&bytes)).unwrap();
    assert_eq!(received.view::<Sample>().unwrap().seq().get(), 7);
    drop(received);
    assert_eq!(buffer.holders(), 1);

    // The recorded layout holds: another one drifts, and a closed buffer takes no new view.
    let drift = buffer.view::<Other>().err().unwrap();
    assert_eq!(drift.code, "ERR_REXC_LAYOUT_DRIFT", "{}", drift.message);
    buffer.close();
    assert!(buffer.is_closed());
    assert_eq!(buffer.view::<Sample>().err().unwrap().code, "ERR_REXC_BUFFER_CLOSED");
    assert_eq!(view.seq().get(), 7, "a view made before closing keeps working");

    drop(buffer);
    assert_eq!(RexcBuffer::live_blocks(), live, "the last reference frees the block");
}

#[test]
fn a_rexc_buf_frees_its_bytes_without_swift() {
    // A closure's result or a call's bytes: malloc'd memory that dropping frees with libc `free`, never through Swift.
    let ptr = unsafe { malloc(16) };
    unsafe { std::ptr::write_bytes(ptr, 1, 16) };
    let buf = RexcBuf { ptr, len: 16, cap: 16 };
    assert_eq!(buf.as_slice(), &[1; 16]);
    drop(buf);
    drop(RexcBuf::empty());
}
