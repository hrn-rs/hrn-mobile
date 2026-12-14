//! Handle table: a handle is `generation << 32 | slot`, so a stale or double-freed handle
//! misses instead of touching memory.

use std::sync::{Arc, Mutex, MutexGuard};

use hrn_edge_e2ee::{ClientHs, Opener, Sealer};

pub(crate) struct Session {
    pub(crate) sealer: Sealer,
    pub(crate) opener: Opener,
}

pub(crate) enum Item {
    Hs(Box<ClientHs>),
    Sess(Arc<Mutex<Session>>),
}

struct Entry {
    generation: u32,
    item: Option<Item>,
}

pub(crate) struct Slab {
    entries: Vec<Entry>,
    free: Vec<u32>,
}

static SLAB: Mutex<Slab> = Mutex::new(Slab {
    entries: Vec::new(),
    free: Vec::new(),
});

/// The tables stay consistent even if a holder panicked, so poisoning is ignored.
pub(crate) fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

fn split(handle: u64) -> (u32, usize) {
    ((handle >> 32) as u32, (handle & 0xffff_ffff) as usize)
}

impl Slab {
    fn entry(&mut self, handle: u64) -> Option<&mut Entry> {
        let (generation, slot) = split(handle);
        self.entries
            .get_mut(slot)
            .filter(|e| e.generation == generation && e.item.is_some())
    }

    fn insert(&mut self, item: Item) -> Option<u64> {
        let slot = match self.free.pop() {
            Some(slot) => slot,
            None => {
                let slot = u32::try_from(self.entries.len()).ok()?;
                self.entries.push(Entry {
                    generation: 1,
                    item: None,
                });
                slot
            }
        };
        let e = self.entries.get_mut(slot as usize)?;
        e.item = Some(item);
        Some(u64::from(e.generation) << 32 | u64::from(slot))
    }

    fn remove(&mut self, handle: u64) -> Option<Item> {
        let (_, slot) = split(handle);
        let e = self.entry(handle)?;
        let item = e.item.take();
        e.generation = e.generation.checked_add(1).unwrap_or(1);
        self.free.push(slot as u32);
        item
    }
}

pub(crate) fn insert(item: Item) -> Option<u64> {
    lock(&SLAB).insert(item)
}

/// Removes and returns a handshake; a session handle is left alone.
pub(crate) fn take_hs(handle: u64) -> Option<Box<ClientHs>> {
    let mut slab = lock(&SLAB);
    if !matches!(slab.entry(handle)?.item, Some(Item::Hs(_))) {
        return None;
    }
    match slab.remove(handle)? {
        Item::Hs(hs) => Some(hs),
        Item::Sess(_) => None,
    }
}

pub(crate) fn session(handle: u64) -> Option<Arc<Mutex<Session>>> {
    match lock(&SLAB).entry(handle)?.item.as_ref()? {
        Item::Sess(s) => Some(Arc::clone(s)),
        Item::Hs(_) => None,
    }
}

pub(crate) fn free(handle: u64) {
    let item = lock(&SLAB).remove(handle);
    drop(item);
}
