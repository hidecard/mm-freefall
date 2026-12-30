//! Instant commands: the small set of requests that never need a
//! planner model. "scroll down" should feel instant and work offline,
//! in English or Burmese, so it is matched by this grammar first and
//! only falls through to a planner when nothing matches (`None`).
//!
//! Matching is case-insensitive, ignores trailing punctuation and a
//! leading/following "please". Payloads (`type …`, `open …`) keep
//! their original case. Key chords use `cmd`; executors map it to
//! Ctrl on Windows/Linux/Android.
//!
//! `again` and `a little more/less` need the previous action, so use
//! [`parse_request_with_last`]; [`parse_request`] is the no-history
//! shortcut and returns `None` for those phrases.

use crate::action::{normalise_keys, Action, SCROLL_LARGE, SCROLL_SMALL, SCROLL_STEP};

/// Parse a request with no history. See [`parse_request_with_last`].
pub fn parse_request(text: &str) -> Option<Vec<Action>> {
    parse_request_with_last(text, None)
}

/// Parse a request, with the previous action for `again` /
/// `a little more` / `a little less` (and their Burmese forms).
pub fn parse_request_with_last(text: &str, last: Option<&Action>) -> Option<Vec<Action>> {
    let cleaned = clean(text);
    if cleaned.is_empty() {
        return None;
    }
    let lower = cleaned.to_ascii_lowercase();

    // --- repeat / adjust -------------------------------------------------
    if matches!(
        lower.as_str(),
        "again" | "repeat" | "do it again" | "one more time"
    ) || matches!(cleaned.as_str(), "နောက်တစ်ခါ" | "ထပ်လုပ်" | "ထပ်လုပ်ပါ")
    {
        return last.map(|a| vec![a.clone()]);
    }
    let more = matches!(lower.as_str(), "a little more" | "more" | "a bit more")
        || matches!(cleaned.as_str(), "နည်းနည်းထပ်" | "ထပ်နည်းနည်း");
    let less = matches!(
        lower.as_str(),
        "a little less" | "less" | "a bit less" | "back a little"
    ) || matches!(cleaned.as_str(), "နည်းနည်းလျှော့" | "နည်းနည်းပြန်");
    if more || less {
        return adjust(last?, more);
    }

    // --- scrolling --------------------------------------------------------
    let scroll = |dy: i32| Some(vec![Action::Scroll { dx: 0, dy }]);
    match lower.as_str() {
        "scroll down" | "down" | "page down" => return scroll(SCROLL_STEP),
        "scroll up" | "up" | "page up" => return scroll(-SCROLL_STEP),
        "scroll down a little" | "scroll a little" => return scroll(SCROLL_SMALL),
        "scroll up a little" => return scroll(-SCROLL_SMALL),
        "scroll down a lot" | "scroll to bottom" | "go to bottom" => return scroll(SCROLL_LARGE),
        "scroll up a lot" | "scroll to top" | "go to top" => return scroll(-SCROLL_LARGE),
        "scroll right" => {
            return Some(vec![Action::Scroll {
                dx: SCROLL_STEP,
                dy: 0,
            }])
        }
        "scroll left" => {
            return Some(vec![Action::Scroll {
                dx: -SCROLL_STEP,
                dy: 0,
            }])
        }
        _ => {}
    }
    match cleaned.as_str() {
        "အောက်ဆင်း" | "အောက်ကိုဆင်း" | "အောက်ဆင်းပါ" => {
            return scroll(SCROLL_STEP)
        }
        "အပေါ်တက်" | "အပေါ်ကိုတက်" | "အပေါ်တက်ပါ" => {
            return scroll(-SCROLL_STEP)
        }
        "အောက်နည်းနည်းဆင်း" => return scroll(SCROLL_SMALL),
        "အပေါ်နည်းနည်းတက်" => return scroll(-SCROLL_SMALL),
        _ => {}
    }

    // --- tabs, zoom, navigation ------------------------------------------
    let press = |keys: &str| {
        Some(vec![Action::Press {
            keys: keys.to_string(),
        }])
    };
    match lower.as_str() {
        "next tab" | "switch tab" => return press("ctrl+tab"),
        "previous tab" | "prev tab" => return press("ctrl+shift+tab"),
        "new tab" | "open new tab" => return press("ctrl+t"),
        "close tab" => return press("ctrl+w"),
        "zoom in" | "make it bigger" | "bigger" => return press("cmd+="),
        "zoom out" | "make it smaller" | "smaller" => return press("cmd+-"),
        "go back" | "back" => return press("alt+left"),
        "go forward" | "forward" => return press("alt+right"),
        "go home" | "home" | "home screen" => {
            return Some(vec![Action::OpenApp {
                name: "Home".to_string(),
            }])
        }
        "refresh" | "reload" => return press("cmd+r"),
        "copy" => return press("cmd+c"),
        "paste" => return press("cmd+v"),
        "undo" => return press("cmd+z"),
        "select all" => return press("cmd+a"),
        "enter" | "press enter" | "ok" => return press("enter"),
        "escape" | "cancel" | "close this" => return press("escape"),
        _ => {}
    }
    match cleaned.as_str() {
        "နောက်ပြန်" | "နောက်ဆုတ်" | "နောက်ပြန်ပါ" => {
            return press("alt+left")
        }
        "အိမ်ပြန်" | "အိမ်ပြန်ပါ" | "ပင်မမျက်နှာပြင်" => {
            return Some(vec![Action::OpenApp {
                name: "Home".to_string(),
            }])
        }
        "ချဲ့" | "ချဲ့ပါ" | "ကြီးအောင်လုပ်" => {
            return press("cmd+=")
        }
        "ချုံ့" | "ချုံ့ပါ" | "သေးအောင်လုပ်" => {
            return press("cmd+-")
        }
        "နောက် tab" | "နောက်တက်ဘ်" => return press("ctrl+tab"),
        "တက်ဘ်အသစ်" | "tab အသစ်" => return press("ctrl+t"),
        "နှိပ်" | "နှိပ်ပါ" => {
            return Some(vec![Action::Click { x: -1, y: -1 }])
        }
        _ => {}
    }

    // --- screenshot (Phase 2: gate always confirms it) -------------------
    match lower.as_str() {
        "screenshot" | "take a screenshot" | "take screenshot" | "capture screen"
        | "capture the screen" => return Some(vec![Action::Screenshot]),
        _ => {}
    }
    match cleaned.as_str() {
        "screenshot ရိုက်ပါ" | "screenshot ရိုက်" | "စခရင်ရှော့ ရိုက်ပါ" | "မျက်နှာပြင် ရိုက်ပါ" | "မျက်နှာပြင်ရိုက်ပါ" => {
            return Some(vec![Action::Screenshot])
        }
        _ => {}
    }

    // --- payload commands (original case preserved) -----------------------
    if let Some(rest) = strip_prefix_ci(&cleaned, "press ") {
        let keys = spoken_keys(rest);
        if !keys.is_empty() {
            return Some(vec![Action::Press { keys }]);
        }
        return None;
    }
    if let Some(rest) = strip_prefix_ci(&cleaned, "type ") {
        let text = rest.trim().trim_start_matches(':').trim();
        if !text.is_empty() {
            return Some(vec![Action::Type {
                text: text.to_string(),
            }]);
        }
        return None;
    }
    if let Some(rest) = strip_prefix_ci(&cleaned, "say ") {
        let text = rest.trim();
        if !text.is_empty() {
            return Some(vec![Action::Say {
                text: text.to_string(),
            }]);
        }
        return None;
    }
    if let Some(rest) = strip_prefix_ci(&cleaned, "open ") {
        return open_app(rest);
    }
    // Burmese word order: "<app> ဖွင့်" / "<app> ဖွင့်ပါ".
    for suffix in [" ဖွင့်ပါ", " ဖွင့်"] {
        if let Some(name) = cleaned.strip_suffix(suffix) {
            return open_app(name);
        }
    }
    if let Some(rest) = strip_prefix_ci(&cleaned, "click ") {
        let nums: Vec<i32> = rest
            .split(|c: char| c.is_whitespace() || c == ',')
            .filter_map(|t| t.parse::<i32>().ok())
            .collect();
        if nums.len() == 2 {
            return Some(vec![Action::Click {
                x: nums[0],
                y: nums[1],
            }]);
        }
        if matches!(
            rest.trim().to_ascii_lowercase().as_str(),
            "here" | "it" | "that"
        ) {
            return Some(vec![Action::Click { x: -1, y: -1 }]);
        }
        return None; // "click the red button" needs a planner to locate it
    }
    if lower == "click" {
        return Some(vec![Action::Click { x: -1, y: -1 }]);
    }
    if let Some(rest) = strip_prefix_ci(&cleaned, "wait ") {
        if let Ok(action) = Action::parse_line(&format!(
            "wait {}",
            rest.replace(" seconds", "s").replace(" second", "s")
        )) {
            return Some(vec![action]);
        }
        return None;
    }
    if lower == "wait" || cleaned == "ခဏစောင့်" {
        return Some(vec![Action::Wait { ms: 1000 }]);
    }

    None
}

/// "a little more/less" relative to the previous action: scroll a
/// small step further/back, zoom one more/less notch, or repeat a
/// wait. Anything else has no obvious "more", so `None`.
fn adjust(last: &Action, more: bool) -> Option<Vec<Action>> {
    let sign = if more { 1 } else { -1 };
    match last {
        Action::Scroll { dx, dy } => {
            let (dx, dy) = if dy.abs() >= dx.abs() {
                (0, sign * dy.signum() * SCROLL_SMALL)
            } else {
                (sign * dx.signum() * SCROLL_SMALL, 0)
            };
            Some(vec![Action::Scroll { dx, dy }])
        }
        Action::Press { keys } if keys == "cmd+=" || keys == "cmd+-" => {
            let zoom_in = (keys == "cmd+=") == more;
            Some(vec![Action::Press {
                keys: if zoom_in {
                    "cmd+=".into()
                } else {
                    "cmd+-".into()
                },
            }])
        }
        Action::Wait { ms } => Some(vec![Action::Wait { ms: *ms }]),
        _ => None,
    }
}

fn open_app(raw: &str) -> Option<Vec<Action>> {
    let mut name = raw.trim();
    for prefix in ["the ", "The "] {
        if let Some(rest) = name.strip_prefix(prefix) {
            name = rest;
        }
    }
    for suffix in [" app", " application"] {
        if let Some(rest) = name.strip_suffix(suffix) {
            name = rest;
        }
    }
    let name = name.trim();
    if name.is_empty() || name.eq_ignore_ascii_case("the") {
        None
    } else {
        Some(vec![Action::OpenApp {
            name: name.to_string(),
        }])
    }
}

/// "cmd t", "command plus t", "ctrl+shift+tab" -> canonical chord.
fn spoken_keys(rest: &str) -> String {
    let joined = rest
        .to_ascii_lowercase()
        .replace(" plus ", "+")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join("+");
    normalise_keys(&joined)
}

fn strip_prefix_ci<'a>(text: &'a str, prefix: &str) -> Option<&'a str> {
    // `get` not indexing: a Burmese request must not panic when the
    // ASCII prefix length lands inside a multi-byte character.
    if text
        .get(..prefix.len())
        .is_some_and(|head| head.eq_ignore_ascii_case(prefix))
    {
        Some(&text[prefix.len()..])
    } else {
        None
    }
}

/// Trim whitespace/punctuation and polite filler, keep payload case.
fn clean(text: &str) -> String {
    let mut s = text
        .trim()
        .trim_matches(|c: char| matches!(c, '.' | '!' | '?' | '၊' | '။' | '"'))
        .trim()
        .to_string();
    loop {
        let lower = s.to_ascii_lowercase();
        if let Some(rest) = lower.strip_prefix("please ") {
            s = s[s.len() - rest.len()..].to_string();
        } else if let Some(rest) = lower.strip_suffix(" please") {
            s = s[..rest.len()].to_string();
        } else if let Some(rest) = s.strip_prefix("ကျေးဇူးပြုပြီး ") {
            s = rest.to_string();
        } else {
            break;
        }
        s = s.trim().to_string();
    }
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn one(text: &str) -> Action {
        let v = parse_request(text).unwrap_or_else(|| panic!("no match: {text}"));
        assert_eq!(v.len(), 1);
        v.into_iter().next().unwrap()
    }

    #[test]
    fn english_instant_commands() {
        assert_eq!(
            one("Scroll down!"),
            Action::Scroll {
                dx: 0,
                dy: SCROLL_STEP
            }
        );
        assert_eq!(
            one("please scroll up"),
            Action::Scroll {
                dx: 0,
                dy: -SCROLL_STEP
            }
        );
        assert_eq!(
            one("next tab"),
            Action::Press {
                keys: "ctrl+tab".into()
            }
        );
        assert_eq!(
            one("zoom in"),
            Action::Press {
                keys: "cmd+=".into()
            }
        );
        assert_eq!(
            one("zoom out."),
            Action::Press {
                keys: "cmd+-".into()
            }
        );
        assert_eq!(
            one("press cmd+t"),
            Action::Press {
                keys: "cmd+t".into()
            }
        );
        assert_eq!(
            one("press command plus t"),
            Action::Press {
                keys: "cmd+t".into()
            }
        );
        assert_eq!(one("click"), Action::Click { x: -1, y: -1 });
        assert_eq!(one("click 640 360"), Action::Click { x: 640, y: 360 });
        assert_eq!(
            one("type Hello World"),
            Action::Type {
                text: "Hello World".into()
            }
        );
        assert_eq!(
            one("open Calculator"),
            Action::OpenApp {
                name: "Calculator".into()
            }
        );
        assert_eq!(
            one("open the Notes app"),
            Action::OpenApp {
                name: "Notes".into()
            }
        );
        assert_eq!(
            one("go back"),
            Action::Press {
                keys: "alt+left".into()
            }
        );
        assert_eq!(
            one("go home"),
            Action::OpenApp {
                name: "Home".into()
            }
        );
    }

    #[test]
    fn burmese_instant_commands() {
        assert_eq!(
            one("အောက်ဆင်း"),
            Action::Scroll {
                dx: 0,
                dy: SCROLL_STEP
            }
        );
        assert_eq!(
            one("အပေါ်တက်"),
            Action::Scroll {
                dx: 0,
                dy: -SCROLL_STEP
            }
        );
        assert_eq!(
            one("နောက်ပြန်"),
            Action::Press {
                keys: "alt+left".into()
            }
        );
        assert_eq!(
            one("အိမ်ပြန်"),
            Action::OpenApp {
                name: "Home".into()
            }
        );
        assert_eq!(
            one("Calculator ဖွင့်"),
            Action::OpenApp {
                name: "Calculator".into()
            }
        );
        assert_eq!(
            one("ချဲ့ပါ"),
            Action::Press {
                keys: "cmd+=".into()
            }
        );
    }

    #[test]
    fn again_and_a_little_more_need_last() {
        let last = Action::Scroll {
            dx: 0,
            dy: SCROLL_STEP,
        };
        assert_eq!(parse_request("again"), None);
        assert_eq!(
            parse_request_with_last("again", Some(&last)),
            Some(vec![last.clone()])
        );
        assert_eq!(
            parse_request_with_last("a little more", Some(&last)),
            Some(vec![Action::Scroll {
                dx: 0,
                dy: SCROLL_SMALL
            }])
        );
        assert_eq!(
            parse_request_with_last("a little less", Some(&last)),
            Some(vec![Action::Scroll {
                dx: 0,
                dy: -SCROLL_SMALL
            }])
        );
        assert_eq!(
            parse_request_with_last("နောက်တစ်ခါ", Some(&last)),
            Some(vec![last])
        );
    }

    #[test]
    fn screenshot_commands_english_and_burmese() {
        for text in [
            "take a screenshot",
            "Screenshot!",
            "capture the screen",
            "screenshot ရိုက်ပါ",
            "မျက်နှာပြင် ရိုက်ပါ",
        ] {
            assert_eq!(one(text), Action::Screenshot, "text: {text}");
        }
    }

    #[test]
    fn planner_requests_do_not_match() {
        for text in [
            "book me a flight to Mandalay",
            "click the red button",
            "summarise this page",
            "",
        ] {
            assert_eq!(parse_request(text), None, "text: {text}");
        }
    }
}
