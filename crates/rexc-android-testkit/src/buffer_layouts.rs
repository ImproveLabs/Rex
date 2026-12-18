//! The layouts the buffer scenarios share with Kotlin, and Rust's half of a frame. Shaped like a
//! hand-tracking frame loop's: `Wrist` is a wrist packet and `Gesture` a gesture packet. The Kotlin views (`rexc.test.buffers`) are generated from these by
//! [`kotlin_views`] and checked in; `cargo test` fails when they are out of date (`REXC_REGENERATE=1`
//! rewrites them).

use rexc::rexc_buffer::{self, layout};

// --- Layouts ------------------------------------------------------------------------------------

layout! {
    /// A pose: position, then rotation (7 f32).
    pub struct Pose(PoseView) = 28 {
        tx: f32 = 0, ty: f32 = 4, tz: f32 = 8,
        qx: f32 = 12, qy: f32 = 16, qz: f32 = 20, qw: f32 = 24,
    }

    /// A point (3 f32).
    pub struct Point3(Point3View) = 12 {
        x: f32 = 0, y: f32 = 4, z: f32 = 8,
    }

    /// A hand-tracking wrist packet: Kotlin writes the inputs, Rust the outputs.
    pub struct Wrist(WristView) = 544 {
        op: i32 = 0,
        time: u64 = 8,
        window: Pose = 16,
        point: Point3 = 44,
        aim: Pose = 56,
        hand: Pose = 84,
        head: Point3 = 112,
        limit: f32 = 124,
        step: i32 = 128 out,
        result: Pose = 144 out,
        radius: f32 = 200 out,
        prior: [u8; 168] = 208,
        next: [u8; 168] = 376,
    }

    /// A hand-tracking gesture packet.
    pub struct Gesture(GestureView) = 24 {
        op: i32 = 0,
        input: i32 = 4,
        time: u64 = 8,
        result: i32 = 16 out,
    }

    /// One command Rust hands back for the frame.
    pub struct Command(CommandView) = 32 {
        kind: i32 = 0 out,
        window: i32 = 4 out,
        x: f32 = 8 out,
        y: f32 = 12 out,
        z: f32 = 16 out,
        scale: f32 = 20 out,
        frame: u32 = 24 out,
    }

    /// One frame's exchange: Kotlin's input records, Rust's command records, and two sequence words
    /// for the no-call mode (Kotlin publishes `seq`, Rust answers with `ack`).
    pub struct Frame(FrameView) = 640 {
        seq: u32 = 0 sync,
        ack: u32 = 4 sync,
        wrist: Wrist = 8,
        gesture: Gesture = 552,
        commands: [Command; 2] = 576,
    }
}

/// `Wrist` as a Kotlin build generated before `time` became a `u64`: a drifted layout.
pub mod stale {
    rexc::rexc_buffer::layout! {
        /// The wrist packet as an older build had it.
        pub struct Wrist(WristV0View) = 544 {
            op: i32 = 0,
            time: i64 = 8,
            window: super::Pose = 16,
        }
    }
}

/// The checked-in Kotlin views of these layouts.
pub fn kotlin_views() -> String {
    rexc_buffer::codegen::kotlin("rexc.test.buffers", &[Frame::DESC, stale::Wrist::DESC])
}

// --- The frame computation (Rust's half of a frame) ---------------------------------------------

/// What Rust does with one frame: reads Kotlin's input records, writes its outputs and commands.
#[inline]
pub fn compute(frame: &FrameView<'_>) {
    let wrist = frame.wrist();
    let op = wrist.op().get();
    let time = wrist.time().get();
    let limit = wrist.limit().get();
    let (window, point, aim) = (wrist.window(), wrist.point(), wrist.aim());
    wrist.step().set(op + (time % 7) as i32);
    let result = wrist.result();
    let x = window.tx().get() + point.x().get() * limit;
    let y = window.ty().get() + point.y().get() * limit;
    let z = window.tz().get() + point.z().get() * limit;
    result.tx().set(x);
    result.ty().set(y);
    result.tz().set(z);
    result.qx().set(aim.qx().get());
    result.qy().set(aim.qy().get());
    result.qz().set(aim.qz().get());
    result.qw().set(aim.qw().get());
    let (hand, head) = (wrist.hand(), wrist.head());
    let dx = hand.tx().get() - head.x().get();
    let dy = hand.ty().get() - head.y().get();
    let dz = hand.tz().get() - head.z().get();
    let radius = (dx * dx + dy * dy + dz * dz).sqrt();
    wrist.radius().set(radius);
    let gesture = frame.gesture();
    let input = gesture.input().get();
    gesture.result().set(input * 2 + gesture.op().get());
    let seq = frame.seq().get();
    let commands = frame.commands();
    let first = commands.at(0).unwrap();
    first.kind().set(1);
    first.window().set(op);
    first.x().set(x);
    first.y().set(y);
    first.z().set(z);
    first.scale().set(radius);
    first.frame().set(seq);
    let second = commands.at(1).unwrap();
    second.kind().set(2);
    second.window().set(input);
    second.x().set(limit);
    second.y().set(-limit);
    second.z().set(time as f32);
    second.scale().set(1.0);
    second.frame().set(seq);
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The checked-in Kotlin views match these layouts (REXC_REGENERATE=1 rewrites them).
    #[test]
    fn kotlin_views_are_current() {
        let gradle_project =
            std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../packages/dev/improve/rexc/android/rexc-test");
        let path = rexc_buffer::codegen::kotlin_path(
            &gradle_project,
            None,
            rexc_buffer::codegen::KOTLIN_FILE,
            "rexc.test.buffers",
        );
        let regenerate = std::env::var("REXC_REGENERATE").map(|v| !v.is_empty()).unwrap_or(false);
        rexc_buffer::codegen::sync_file(&path, &kotlin_views(), !regenerate).unwrap();
    }
}
