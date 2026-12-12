use std::marker::PhantomData;

use crate::{Error, Layout, Region, RegionExt};

/// A region bound once to layout `L`: the checks ran in [`Bound::new`], so [`Bound::view`] is free
/// (no call, no allocation). What a long-lived owner such as a frame loop keeps.
pub struct Bound<R: Region, L: Layout> {
    region: R,
    _layout: PhantomData<L>,
}

impl<R: Region, L: Layout> Bound<R, L> {
    pub fn new(region: R) -> Result<Self, Error> {
        region.view::<L>()?;
        Ok(Bound { region, _layout: PhantomData })
    }

    /// The view; it borrows the bound region, so it cannot outlive it.
    #[inline(always)]
    pub fn view(&self) -> L::Ref<'_> {
        // SAFETY: `new` checked size, alignment and layout; the region outlives the borrow.
        unsafe { L::make(self.region.as_ptr()) }
    }

    pub fn region(&self) -> &R {
        &self.region
    }

    pub fn into_region(self) -> R {
        self.region
    }
}
