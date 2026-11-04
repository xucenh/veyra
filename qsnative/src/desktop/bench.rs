//! Hidden one-shot mode: `qsnative desktop-bench [query]`.
//!
//! Prints scan cost, index size, query latency and RSS so a commit can carry
//! measured numbers instead of an opinion. No new dependency, no build gate.

use std::time::Instant;

use super::{dirs, index, locale, parse::Entry, query, Usage};

fn field_kb(name: &str) -> u64 {
    let Ok(text) = std::fs::read_to_string("/proc/self/status") else {
        return 0;
    };
    for line in text.lines() {
        if let Some(rest) = line.strip_prefix(name) {
            if let Some(kb) = rest.split_whitespace().next() {
                return kb.parse().unwrap_or(0);
            }
        }
    }
    0
}

fn heap_bytes(entries: &[Entry]) -> usize {
    let strings = |e: &Entry| {
        e.id.len()
            + e.name.len()
            + e.icon.len()
            + e.startup_class.len()
            + e.working_directory.len()
            + e.command.iter().map(|a| a.len()).sum::<usize>()
            + e.tokens.iter().map(|t| t.len()).sum::<usize>()
    };
    entries
        .iter()
        .map(|e| std::mem::size_of::<Entry>() + strings(e))
        .sum()
}

pub fn run(arg: Option<String>) -> Result<(), String> {
    let text = arg.unwrap_or_else(|| "fire".to_string());
    let dirs = dirs();
    let locale = locale();
    let rss_before = field_kb("VmRSS:");

    let t0 = Instant::now();
    let idx = index::scan(&dirs, &locale);
    let scan_ms = t0.elapsed().as_secs_f64() * 1000.0;

    let usage = Usage::default();
    let mut times = Vec::with_capacity(1000);
    let mut rows = 0;
    for _ in 0..1000 {
        let t = Instant::now();
        rows = query::rank(&idx.entries, &usage, &text).len();
        times.push(t.elapsed().as_secs_f64() * 1000.0);
    }
    times.sort_by(f64::total_cmp);
    let pick = |p: f64| times[((times.len() - 1) as f64 * p) as usize];

    println!("dirs        {}", dirs.iter().map(|d| d.display().to_string()).collect::<Vec<_>>().join(":"));
    println!("locale      {locale:?}");
    println!("query       {text:?}");
    println!("entries     {}", idx.entries.len());
    println!("scan        {scan_ms:.2} ms");
    println!("index       {:.1} KiB (struct + strings, estimate)", heap_bytes(&idx.entries) as f64 / 1024.0);
    println!("rank        p50 {:.3} ms · p95 {:.3} ms · {rows} rows · 1000 runs", pick(0.50), pick(0.95));
    println!("rss         {rss_before} KiB → {} KiB · peak {} KiB", field_kb("VmRSS:"), field_kb("VmHWM:"));
    Ok(())
}
