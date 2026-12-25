//! Counts the memory polars holds, so that the Julia side can tell when to collect garbage: to
//! Julia's collector, a handle is a few bytes, however large the frame behind it.

use std::alloc::{GlobalAlloc, Layout, System};
use std::sync::atomic::{AtomicUsize, Ordering};

static IN_USE: AtomicUsize = AtomicUsize::new(0);

/// Smaller allocations are left out. They are the many ones, where counting would cost something.
const COUNTED_FROM: usize = 4096;

/// The system allocator, which is also the default, with a count.
struct Counting;

#[global_allocator]
static ALLOCATOR: Counting = Counting;

fn count(size: usize) {
    if size >= COUNTED_FROM {
        IN_USE.fetch_add(size, Ordering::Relaxed);
    }
}

fn uncount(size: usize) {
    if size >= COUNTED_FROM {
        IN_USE.fetch_sub(size, Ordering::Relaxed);
    }
}

// SAFETY: every method passes its arguments on to `System` as they are, and returns its result.
unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let ptr = System.alloc(layout);
        if !ptr.is_null() {
            count(layout.size());
        }
        ptr
    }

    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        let ptr = System.alloc_zeroed(layout);
        if !ptr.is_null() {
            count(layout.size());
        }
        ptr
    }

    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        let new_ptr = System.realloc(ptr, layout, new_size);
        if !new_ptr.is_null() {
            count(new_size);
            uncount(layout.size());
        }
        new_ptr
    }

    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        System.dealloc(ptr, layout);
        uncount(layout.size());
    }
}

/// The memory polars holds at the moment, in bytes.
#[no_mangle]
pub extern "C" fn polars_memory_in_use() -> usize {
    IN_USE.load(Ordering::Relaxed)
}
