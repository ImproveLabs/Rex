//! A borrowed listener argument must survive the return to its caller.
//! The derives copy just the declared fields without requiring a user Clone impl.
use std::{collections::HashMap, sync::Arc};
pub trait Snapshot<T = Self> {
    fn snapshot(&self) -> T;
}
macro_rules! copy {
   ($($ty:ty),*)=>{$(impl Snapshot for $ty{
      fn snapshot(&self)->Self{self.clone()}
   })*}
}
copy!(bool, i8, i16, i32, i64, u8, u16, u32, u64, f32, f64, String, crate::Url, crate::Date);
impl Snapshot<String> for str {
    fn snapshot(&self) -> String {
        self.to_owned()
    }
}
impl<T> Snapshot for Arc<T> {
    fn snapshot(&self) -> Self {
        self.clone()
    }
}
impl<T: Snapshot> Snapshot<Vec<T>> for [T] {
    fn snapshot(&self) -> Vec<T> {
        self.iter().map(Snapshot::snapshot).collect()
    }
}
impl<T: Snapshot> Snapshot for Vec<T> {
    fn snapshot(&self) -> Self {
        self.as_slice().snapshot()
    }
}
impl<T: Snapshot> Snapshot for Option<T> {
    fn snapshot(&self) -> Self {
        self.as_ref().map(Snapshot::snapshot)
    }
}
impl<T: Snapshot> Snapshot for HashMap<String, T> {
    fn snapshot(&self) -> Self {
        self.iter().map(|(k, v)| (k.clone(), v.snapshot())).collect()
    }
}
