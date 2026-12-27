//! Who goes next. Safety is a budget that no bid can touch; bids only decide the order inside it.
#[derive(Clone, Debug)]
pub struct Claim { pub id: u32, pub mb: u64, pub least_mb: u64, pub secs: u64, pub bid: u32, pub asked: u64, pub first: bool, pub uses: Vec<String>, pub by: u32 }      // by: which agent. It decides nothing here
#[derive(Clone, Debug)]
pub struct Running { pub claim: Claim, pub ends: u64 }
#[derive(Clone, Copy, Debug)]
pub struct Room { pub total_mb: u64, pub floor_mb: u64, pub others_mb: u64 }   // others: everything agents didn't claim, as measured now
#[derive(Clone, Debug, PartialEq)]
pub enum Answer { Go { mb: u64, price: u32 }, Wait { behind: Option<u32>, about_secs: u64 }, TooBig { most_mb: u64 } }

/// What is always kept free: 3 GB, but never under a tenth of the computer's memory or over a fifth.
pub fn keep_free(total_mb: u64) -> u64 { 3_072u64.clamp(total_mb / 10, total_mb / 5) }
/// (warn below, safe again above) in percent free. Agents may use everything down to the floor, so warnings start just under it.
pub fn lines(total_mb: u64, floor_mb: u64) -> (u64, u64) { let keep = floor_mb * 100 / total_mb.max(1); (keep.saturating_sub(2).clamp(8, 15), (keep + 2).min(20)) }

impl Room {
    /// What agents may hold between them. Never goes below zero, and never eats the floor.
    pub fn for_agents(&self) -> u64 { self.total_mb.saturating_sub(self.floor_mb).saturating_sub(self.others_mb) }
}
/// Waiting counts: one point for every ten seconds, so nobody waits forever.
fn rank(c: &Claim, now: u64) -> (bool, u64) { (c.first, c.bid as u64 + now.saturating_sub(c.asked) / 10) }

pub fn decide(waiting: &[Claim], running: &[Running], room: Room, now: u64) -> Vec<(u32, Answer)> {
    let budget = room.for_agents();
    let mut left = budget.saturating_sub(running.iter().map(|r| r.claim.mb).sum());
    let mut busy: Vec<(&str, u32, u64)> = running.iter().flat_map(|r| r.claim.uses.iter().map(move |u| (u.as_str(), r.claim.id, r.ends))).collect();
    let mut ends: Vec<(u64, u64)> = running.iter().map(|r| (r.ends.max(now), r.claim.mb)).collect();
    let mut line: Vec<&Claim> = waiting.iter().collect();
    line.sort_by(|a, b| rank(b, now).cmp(&rank(a, now)).then(a.asked.cmp(&b.asked)).then(a.id.cmp(&b.id)));
    let mut held: Option<(u64, u64)> = None;      // when the first one waiting for memory can start, and what will be spare then
    let mut out: Vec<(u32, Answer)> = Vec::with_capacity(line.len());
    for c in &line {
        if c.least_mb > room.total_mb.saturating_sub(room.floor_mb) { out.push((c.id, Answer::TooBig { most_mb: room.total_mb.saturating_sub(room.floor_mb) })); continue }
        if let Some(&(_, id, end)) = c.uses.iter().find_map(|u| busy.iter().find(|b| b.0 == u)) { out.push((c.id, Answer::Wait { behind: Some(id), about_secs: end.saturating_sub(now) })); continue }
        let mb = if c.mb <= left { c.mb } else if c.least_mb <= left { left } else { 0 };
        // A small job may slip in, but only if it can't make the one ahead wait any longer.
        let harmless = match held { None => true, Some((start, spare)) => now + c.secs <= start || mb <= spare };
        if mb > 0 && harmless {
            left -= mb;
            if let Some((start, spare)) = held.as_mut() { if now + c.secs > *start { *spare -= mb } }
            ends.push((now + c.secs, mb)); busy.extend(c.uses.iter().map(|u| (u.as_str(), c.id, now + c.secs)));
            out.push((c.id, Answer::Go { mb, price: 0 }));
        } else {
            let (mut free, mut start) = (left, now); ends.sort_unstable();
            for &(e, m) in &ends { if free >= c.least_mb { break } free += m; start = e; }
            if held.is_none() { held = Some((start, free.saturating_sub(c.mb.min(free)))); }
            out.push((c.id, Answer::Wait { behind: None, about_secs: start.saturating_sub(now) }));
        }
    }
    // The winner pays what the best of those left waiting bid, never more than its own. That takes away most of the reason to shout.
    let next = line.iter().filter(|c| out.iter().any(|(i, a)| *i == c.id && matches!(a, Answer::Wait { behind: None, .. }))).map(|c| c.bid).max().unwrap_or(0);
    for (id, a) in &mut out { if let Answer::Go { price, .. } = a { *price = next.min(line.iter().find(|c| c.id == *id).map_or(0, |c| c.bid)); } }
    out
}

/// Memory is short by `short_mb`. Ask the lowest bidders first, and only as many as it takes.
pub fn yield_order(running: &[Running], short_mb: u64) -> Vec<u32> {
    let mut r: Vec<&Running> = running.iter().filter(|r| !r.claim.first).collect(); r.sort_by_key(|r| (r.claim.bid, std::cmp::Reverse(r.claim.mb)));
    let mut got = 0; r.into_iter().take_while(|r| { let more = got < short_mb; got += r.claim.mb; more }).map(|r| r.claim.id).collect()
}

#[cfg(test)]
mod tests { use super::*;
    fn c(id: u32, mb: u64, secs: u64, bid: u32) -> Claim { Claim { id, mb, least_mb: mb, secs, bid, asked: 0, first: false, uses: vec![], by: 0 } }
    const R: Room = Room { total_mb: 16_384, floor_mb: 2_458, others_mb: 5_926 };     // leaves 8,000
    struct Rng(u64); impl Rng { fn n(&mut self, m: u64) -> u64 { self.0 ^= self.0 << 13; self.0 ^= self.0 >> 7; self.0 ^= self.0 << 17; self.0 % m } }
    #[test] fn no_bid_buys_the_floor() { assert!(matches!(decide(&[c(1, 8_001, 60, u32::MAX)], &[], R, 0)[0].1, Answer::Wait { .. })); assert!(matches!(decide(&[c(1, 14_000, 60, u32::MAX)], &[], R, 0)[0].1, Answer::TooBig { most_mb: 13_926 })); }
    #[test] fn higher_bid_goes_first_and_pays_the_next_bid() { let a = decide(&[c(1, 5_000, 60, 10), c(2, 5_000, 60, 30)], &[], R, 0); assert_eq!(a[0], (2, Answer::Go { mb: 5_000, price: 10 })); assert!(matches!(a[1], (1, Answer::Wait { about_secs: 60, .. }))); }
    #[test] fn free_when_nobody_waits() { assert_eq!(decide(&[c(1, 5_000, 60, 90)], &[], R, 0)[0].1, Answer::Go { mb: 5_000, price: 0 }); }
    #[test] fn small_jobs_slip_in_without_delaying_the_big_one() { let run = [Running { claim: c(9, 6_000, 100, 5), ends: 100 }]; let a = decide(&[c(1, 7_000, 60, 50), c(2, 1_000, 90, 1), c(3, 2_000, 500, 1)], &run, R, 0); assert!(matches!(a[1], (2, Answer::Go { .. }))); assert!(matches!(a[2], (3, Answer::Wait { .. }))); }
    #[test] fn one_at_a_time_on_the_same_tool() { let mut a = c(1, 100, 60, 5); a.uses = vec!["simulator".into()]; let mut b = c(2, 100, 60, 1); b.uses = a.uses.clone(); let d = decide(&[a, b], &[], R, 0); assert_eq!(d[1].1, Answer::Wait { behind: Some(1), about_secs: 60 }); }
    #[test] fn a_hundred_thousand_rounds_never_cross_the_floor_and_everyone_is_served() {
        let mut r = Rng(0x9E37_79B9_7F4A_7C15); let (mut now, mut id, mut wait, mut run, mut served, mut longest) = (0u64, 0u32, Vec::<Claim>::new(), Vec::<Running>::new(), 0u64, 0u64);
        for round in 0..100_000u64 {
            now += 1 + r.n(5); run.retain(|x| x.ends > now);
            if r.n(12) == 0 && round < 95_000 { id += 1; let mb = 200 + r.n(7_800); wait.push(Claim { id, mb, least_mb: mb / (1 + r.n(3)), secs: 5 + r.n(60), bid: r.n(100) as u32, asked: now, first: false, uses: if r.n(4) == 0 { vec![["xcode", "simulator", "gpu"][r.n(3) as usize].into()] } else { vec![] }, by: 0 }); }
            for (i, a) in decide(&wait, &run, R, now) { if let Answer::Go { mb, price } = a { let k = wait.iter().position(|c| c.id == i).unwrap(); let mut c = wait.swap_remove(k); assert!(price <= c.bid); assert!(mb >= c.least_mb); longest = longest.max(now - c.asked); c.mb = mb; run.push(Running { ends: now + c.secs, claim: c }); served += 1; } }
            let held: u64 = run.iter().map(|x| x.claim.mb).sum(); assert!(held + R.others_mb + R.floor_mb <= R.total_mb, "crossed the floor");
            for t in ["xcode", "simulator", "gpu"] { assert!(run.iter().filter(|x| x.claim.uses.iter().any(|u| u == t)).count() <= 1); }
        }
        assert!(wait.is_empty()); assert_eq!(served, id as u64); eprintln!("{served} jobs served, longest wait {longest} s");
    }
    #[test] fn the_floor_is_a_tenth_to_a_fifth() {
        for (gb, mb, warn, safe) in [(8, 1_638, 15, 20), (16, 3_072, 15, 20), (18, 3_072, 14, 18), (24, 3_072, 10, 14), (32, 3_276, 8, 11), (64, 6_553, 8, 11), (128, 13_107, 8, 11)] { assert_eq!(keep_free(gb * 1024), mb); assert_eq!(lines(gb * 1024, mb), (warn, safe), "{gb} GB"); }
        for t in (4_096..600_000).step_by(37) { let k = keep_free(t); assert!(k >= t / 10 && k <= t / 5); let (w, s) = lines(t, k); assert!(w > 6 && w < s && w <= k * 100 / t); }
    }
    #[test] fn lowest_bidder_yields_first() { let r = [Running { claim: c(1, 3_000, 60, 40), ends: 60 }, Running { claim: c(2, 2_000, 60, 5), ends: 60 }]; assert_eq!(yield_order(&r, 1_500), vec![2]); assert_eq!(yield_order(&r, 2_500), vec![2, 1]); }
}
