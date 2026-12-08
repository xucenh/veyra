//! Ranking: pure. No filesystem, no environment, no database.
//!
//! Lower score is better. One comparator serves typed and empty queries:
//! score, then usage count desc, then last-used desc, then snapshot order.

use std::collections::HashMap;

use super::parse::Entry;

#[derive(Default)]
pub struct Usage {
    pub counts: HashMap<String, i64>,
    pub last: HashMap<String, i64>,
}

impl Usage {
    pub fn apply(&mut self, id: &str, count: i64, last: i64) {
        self.counts.insert(id.to_string(), count);
        self.last.insert(id.to_string(), last);
    }

    fn count(&self, id: &str) -> i64 {
        self.counts.get(id).copied().unwrap_or(0)
    }

    fn last(&self, id: &str) -> i64 {
        self.last.get(id).copied().unwrap_or(0)
    }
}

/// Every matching entry, best first. The caller applies the row cap so `total`
/// stays honest.
pub fn rank<'a>(entries: &'a [Entry], usage: &Usage, text: &str) -> Vec<&'a Entry> {
    let tokens: Vec<String> = text
        .split_whitespace()
        .map(str::to_lowercase)
        .filter(|t| !t.is_empty())
        .collect();
    let mut hits: Vec<(u32, i64, i64, usize, &Entry)> = Vec::new();
    for (order, entry) in entries.iter().enumerate() {
        let Some(score) = score(entry, &tokens) else {
            continue;
        };
        hits.push((
            score,
            usage.count(&entry.id),
            usage.last(&entry.id),
            order,
            entry,
        ));
    }
    hits.sort_by(|a, b| {
        a.0.cmp(&b.0)
            .then_with(|| b.1.cmp(&a.1))
            .then_with(|| b.2.cmp(&a.2))
            .then_with(|| a.3.cmp(&b.3))
    });
    hits.into_iter().map(|h| h.4).collect()
}

/// One page of ranked rows plus the honest match count.
///
/// `NoDisplay=true` entries are skipped unless `include_hidden`: they are URL
/// handlers and tweak tools that duplicate a real app's name
/// (`throne-url-handler.desktop` beside `Throne.desktop`) and belong in no
/// launcher list. The filter runs before the cap, so `total` stays the number
/// of rows the caller could page through.
pub fn page<'a>(
    entries: &'a [Entry],
    usage: &Usage,
    text: &str,
    limit: usize,
    include_hidden: bool,
) -> (usize, Vec<&'a Entry>) {
    let hits = rank(entries, usage, text);
    let mut total = 0usize;
    let mut rows = Vec::with_capacity(hits.len().min(limit));
    for entry in hits {
        if !include_hidden && entry.no_display {
            continue;
        }
        total += 1;
        if rows.len() < limit {
            rows.push(entry);
        }
    }
    (total, rows)
}

/// AND over tokens: a token that matches nothing rejects the entry.
fn score(entry: &Entry, tokens: &[String]) -> Option<u32> {
    if tokens.is_empty() {
        return Some(0);
    }
    let name = entry.name.to_lowercase();
    let mut total = 0u32;
    for token in tokens {
        total += one(&name, &entry.tokens, token)?;
    }
    Some(total)
}

/// Best field wins for one token; the name outranks the extra tokens.
fn one(name: &str, extras: &[String], token: &str) -> Option<u32> {
    let mut best = field(name, token, 0);
    for extra in extras {
        if let Some(s) = field(extra, token, 50) {
            best = Some(best.map_or(s, |b| b.min(s)));
        }
    }
    best
}

fn field(hay: &str, token: &str, base: u32) -> Option<u32> {
    if hay == token {
        return Some(base);
    }
    if hay.starts_with(token) {
        return Some(base + 10);
    }
    if word_start(hay, token) {
        return Some(base + 20);
    }
    if hay.contains(token) {
        return Some(base + 30);
    }
    if subsequence(hay, token) {
        return Some(base + 40);
    }
    None
}

fn word_start(hay: &str, token: &str) -> bool {
    hay.match_indices(token).any(|(i, _)| {
        hay[..i]
            .chars()
            .next_back()
            .map(|c| !c.is_alphanumeric())
            .unwrap_or(true)
    })
}

fn subsequence(hay: &str, token: &str) -> bool {
    let mut chars = hay.chars();
    token.chars().all(|t| chars.any(|c| c == t))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(id: &str, name: &str, tokens: &[&str]) -> Entry {
        Entry {
            id: id.to_string(),
            name: name.to_string(),
            icon: String::new(),
            startup_class: String::new(),
            command: vec![id.to_string()],
            working_directory: String::new(),
            run_in_terminal: false,
            no_display: false,
            tokens: tokens.iter().map(|t| t.to_string()).collect(),
        }
    }

    fn names<'a>(hits: &[&'a Entry]) -> Vec<&'a str> {
        hits.iter().map(|e| e.name.as_str()).collect()
    }

    #[test]
    fn tiers_and_extra_tokens() {
        let entries = vec![
            entry("a", "Firefox", &["firefox"]),
            entry("b", "Files", &["nautilus"]),
            entry("c", "Firefox Developer", &[]),
            entry("d", "Profile Editor", &["profile"]),
        ];
        let usage = Usage::default();
        assert_eq!(names(&rank(&entries, &usage, "firefox")), vec!["Firefox", "Firefox Developer"]);
        // exec basename matches at name-tier + 50, name matches still win
        assert_eq!(names(&rank(&entries, &usage, "nautilus")), vec!["Files"]);
        assert_eq!(names(&rank(&entries, &usage, "nau")), vec!["Files"]);
        assert_eq!(names(&rank(&entries, &usage, "zzz")), Vec::<&str>::new());
        assert_eq!(
            names(&rank(&entries, &usage, "fire dev")),
            vec!["Firefox Developer"]
        );
    }

    #[test]
    fn usage_never_beats_a_stronger_match() {
        let entries = vec![
            entry("weak.desktop", "Xmpp Client", &[]),
            entry("strong.desktop", "Chat", &["chat"]),
        ];
        let mut usage = Usage::default();
        usage.apply("weak.desktop", 99, 999);
        assert_eq!(names(&rank(&entries, &usage, "chat")), vec!["Chat"]);
    }

    #[test]
    fn empty_query_is_usage_then_name_order() {
        let entries = vec![
            entry("b.desktop", "Beta", &[]),
            entry("a.desktop", "Alpha", &[]),
            entry("used.desktop", "Zulu", &[]),
        ];
        let mut usage = Usage::default();
        usage.apply("used.desktop", 3, 100);
        usage.apply("a.desktop", 3, 200);
        assert_eq!(
            names(&rank(&entries, &usage, "")),
            vec!["Alpha", "Zulu", "Beta"] // equal count -> newer first
        );
    }

    #[test]
    fn page_drops_no_display_but_keeps_it_for_lookups() {
        // The real shape: a URL handler generated next to the real entry, same
        // Name, different id (`throne-url-handler.desktop` / `Throne.desktop`).
        let mut handler = entry("throne-url-handler.desktop", "Throne", &["throne"]);
        handler.no_display = true;
        let entries = vec![
            handler,
            entry("Throne.desktop", "Throne", &["throne"]),
            entry("omher-handler.desktop", "omher", &["omher"]),
        ];
        let usage = Usage::default();

        let (total, rows) = page(&entries, &usage, "throne", 200, false);
        assert_eq!(names(&rows), vec!["Throne"]);
        assert_eq!(total, 1);

        let (total, rows) = page(&entries, &usage, "throne", 200, true);
        assert_eq!(rows.len(), 2);
        assert_eq!(total, 2);

        // A hidden entry carrying the same haystacks is dropped either way.
        let (total, rows) = page(&entries, &usage, "omher", 200, false);
        assert_eq!(names(&rows), vec!["omher"]);
        assert_eq!(total, 1);
    }

    #[test]
    fn page_total_is_honest_past_the_limit() {
        let entries: Vec<Entry> = (0..5)
            .map(|i| entry(&format!("app{i}.desktop"), &format!("App {i}"), &[]))
            .collect();
        let usage = Usage::default();
        let (total, rows) = page(&entries, &usage, "app", 2, false);
        assert_eq!(rows.len(), 2);
        assert_eq!(total, 5);
    }

    #[test]
    fn deterministic_over_255_generated_entries() {
        let entries: Vec<Entry> = (0..255)
            .map(|i| entry(&format!("app{i}.desktop"), &format!("App {i}"), &[]))
            .collect();
        let usage = Usage::default();
        let hits = rank(&entries, &usage, "app");
        assert_eq!(hits.len(), 255);
        let again = rank(&entries, &usage, "app");
        assert_eq!(names(&hits), names(&again));
        // Equal scores fall back to snapshot order, never to hash order.
        let expected: Vec<&str> = entries.iter().map(|e| e.name.as_str()).collect();
        assert_eq!(names(&hits), expected);
    }
}
