//! What runs in Docker, as one section that any page can hold.
use super::{finish::{regular, size}, *};
use crate::containers::Engine;

impl Ui {
    pub fn containers(&self, ui: &mut Egui, all: &[Engine], looked: bool) {
        let c = self.c; let used: u64 = all.iter().map(|e| e.used() >> 20).sum(); self.titled(ui, "Containers", &if used > 0 { size(used) } else { String::new() });
        if all.is_empty() { self.words(ui, if looked { "Docker isn\u{2019}t running, or this account may not ask it." } else { "Looking\u{2026}" }, regular(12.5), c.quiet) }
        for e in all {
            self.words(ui, &e.words(), regular(12.5), if e.full() { c.heavy } else { c.quiet }); ui.add_space(8.0);
            for x in e.all.iter().take(8) { self.pair(ui, &x.title(), &x.bytes.map_or(String::new(), |b| size(b >> 20)), true); self.words(ui, &x.words(), regular(12.0), if x.matters() { c.heavy } else { c.quiet }); ui.add_space(8.0) }
            let more = e.all.len().saturating_sub(8) + e.more; if more > 0 { self.words(ui, &format!("and {more} more"), regular(12.0), c.quiet) }
        }
    }
}
