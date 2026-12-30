//! The one-command-per-line action protocol.
//!
//! Every plan in Mm Freefall — whether it came from the instant grammar,
//! a planner model, the Go brain, or a Zepa pack — is expressed as plain
//! text lines, one action per line:
//!
//! ```text
//! click 640 360
//! type hello world
//! press cmd+t
//! scroll down
//! drag 100 200 400 200
//! open Calculator
//! wait 500
//! say Done
//! screenshot
//! ```
//!
//! The core only *describes* actions. It never clicks, types, or opens
//! anything itself; an executor (Go brain on desktop, Android
//! accessibility service on phone) performs them after the safety gate
//! in [`crate::gate`] has approved each line.
//!
//! Coordinates are screen pixels with the origin at the top-left.
//! `click -1 -1` is a sentinel meaning "at the current pointer
//! position"; the executor resolves it and the gate exempts exactly
//! that pair from bounds checking. Scroll amounts are wheel notches:
//! positive `dy` scrolls down, positive `dx` scrolls right.

use std::fmt;

/// Default scroll amount, in wheel notches, for `scroll down` etc.
pub const SCROLL_STEP: i32 = 5;
/// Small scroll amount for "a little more".
pub const SCROLL_SMALL: i32 = 2;
/// Large scroll amount for "scroll down a lot".
pub const SCROLL_LARGE: i32 = 10;

/// One planned step. See the module docs for the line protocol.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Action {
    Click {
        x: i32,
        y: i32,
    },
    Type {
        text: String,
    },
    Press {
        keys: String,
    },
    Scroll {
        dx: i32,
        dy: i32,
    },
    Drag {
        from_x: i32,
        from_y: i32,
        to_x: i32,
        to_y: i32,
    },
    OpenApp {
        name: String,
    },
    Wait {
        ms: u64,
    },
    Say {
        text: String,
    },
    /// Capture the screen so it can be shown to the user or sent to
    /// a planner. Added in protocol v0.2 (Phase 2 screen sharing);
    /// the line is additive — older parsers reject it as unknown
    /// rather than misreading it. The gate always confirms it:
    /// a screenshot can contain anything on screen.
    Screenshot,
}

impl Action {
    /// Short verb name, e.g. `"click"`.
    pub fn verb(&self) -> &'static str {
        match self {
            Action::Click { .. } => "click",
            Action::Type { .. } => "type",
            Action::Press { .. } => "press",
            Action::Scroll { .. } => "scroll",
            Action::Drag { .. } => "drag",
            Action::OpenApp { .. } => "open",
            Action::Wait { .. } => "wait",
            Action::Say { .. } => "say",
            Action::Screenshot => "screenshot",
        }
    }

    /// Serialise to the canonical one-line form. `parse_line` of the
    /// result always yields an equal action (round-trip property,
    /// covered by tests).
    pub fn to_line(&self) -> String {
        match self {
            Action::Click { x, y } => format!("click {x} {y}"),
            Action::Type { text } => format!("type {text}"),
            Action::Press { keys } => format!("press {keys}"),
            Action::Scroll { dx, dy } => match (*dx, *dy) {
                (0, SCROLL_STEP) => "scroll down".to_string(),
                (0, d) if d == -SCROLL_STEP => "scroll up".to_string(),
                (SCROLL_STEP, 0) => "scroll right".to_string(),
                (d, 0) if d == -SCROLL_STEP => "scroll left".to_string(),
                (dx, dy) => format!("scroll {dx} {dy}"),
            },
            Action::Drag {
                from_x,
                from_y,
                to_x,
                to_y,
            } => {
                format!("drag {from_x} {from_y} {to_x} {to_y}")
            }
            Action::OpenApp { name } => format!("open {name}"),
            Action::Wait { ms } => format!("wait {ms}"),
            Action::Say { text } => format!("say {text}"),
            Action::Screenshot => "screenshot".to_string(),
        }
    }

    /// Parse one protocol line. Tolerant about case of the verb, extra
    /// whitespace, `click 640,360`, quoted `type "hello"`, and
    /// `wait 2s` / `wait 500ms`. The payload of `type`, `say` and
    /// `open` keeps its original case. Unknown or malformed lines
    /// return `Err` with a human-readable reason — never a guess.
    pub fn parse_line(line: &str) -> Result<Action, String> {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            return Err("empty line".to_string());
        }
        if trimmed.starts_with('#') {
            return Err("comment line, not an action".to_string());
        }
        let (verb_raw, rest) = match trimmed.find(char::is_whitespace) {
            Some(i) => (&trimmed[..i], trimmed[i..].trim()),
            None => (trimmed, ""),
        };
        let verb = verb_raw.to_ascii_lowercase();
        match verb.as_str() {
            "click" => {
                let (x, y) = parse_two_ints(rest, "click")?;
                Ok(Action::Click { x, y })
            }
            "type" => {
                let text = unquote(rest);
                if text.is_empty() {
                    return Err("type needs text to type".to_string());
                }
                Ok(Action::Type {
                    text: text.to_string(),
                })
            }
            "press" => {
                let keys = normalise_keys(rest);
                if keys.is_empty() {
                    return Err("press needs keys, e.g. press cmd+t".to_string());
                }
                Ok(Action::Press { keys })
            }
            "scroll" => parse_scroll(rest),
            "drag" => {
                let nums = parse_ints(rest);
                if nums.len() != 4 {
                    return Err(format!(
                        "drag needs 4 numbers (from_x from_y to_x to_y), got: {rest:?}"
                    ));
                }
                Ok(Action::Drag {
                    from_x: nums[0],
                    from_y: nums[1],
                    to_x: nums[2],
                    to_y: nums[3],
                })
            }
            "open" => {
                let name = unquote(rest);
                if name.is_empty() {
                    return Err("open needs an app name".to_string());
                }
                Ok(Action::OpenApp {
                    name: name.to_string(),
                })
            }
            "wait" => parse_wait(rest),
            "say" => {
                let text = unquote(rest);
                if text.is_empty() {
                    return Err("say needs text to say".to_string());
                }
                Ok(Action::Say {
                    text: text.to_string(),
                })
            }
            "screenshot" => {
                if rest.is_empty() {
                    Ok(Action::Screenshot)
                } else {
                    Err(format!(
                        "screenshot takes no arguments, got: {rest:?}"
                    ))
                }
            }
            other => Err(format!(
                "unknown action {other:?}; expected click/type/press/scroll/drag/open/wait/say/screenshot"
            )),
        }
    }
}

impl fmt::Display for Action {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.to_line())
    }
}

/// Normalise a key chord: lower-case, drop spaces, `command` -> `cmd`,
/// `control` -> `ctrl`, `option` -> `alt`, `return` -> `enter`.
/// Executors map `cmd` to Ctrl on Windows/Linux/Android.
pub fn normalise_keys(raw: &str) -> String {
    raw.split('+')
        .map(|part| {
            let p = part.trim().to_ascii_lowercase().replace(' ', "");
            match p.as_str() {
                "command" | "meta" | "super" | "win" => "cmd".to_string(),
                "control" => "ctrl".to_string(),
                "option" => "alt".to_string(),
                "return" => "enter".to_string(),
                "esc" => "escape".to_string(),
                _ => p,
            }
        })
        .filter(|p| !p.is_empty())
        .collect::<Vec<_>>()
        .join("+")
}

fn unquote(s: &str) -> &str {
    let s = s.trim();
    if s.len() >= 2
        && ((s.starts_with('"') && s.ends_with('"')) || (s.starts_with('\'') && s.ends_with('\'')))
    {
        &s[1..s.len() - 1]
    } else {
        s
    }
}

fn parse_ints(rest: &str) -> Vec<i32> {
    rest.split(|c: char| c.is_whitespace() || c == ',')
        .filter(|t| !t.is_empty())
        .filter_map(|t| t.parse::<i32>().ok())
        .collect()
}

fn parse_two_ints(rest: &str, verb: &str) -> Result<(i32, i32), String> {
    let nums = parse_ints(rest);
    if nums.len() != 2 {
        return Err(format!("{verb} needs 2 numbers (x y), got: {rest:?}"));
    }
    Ok((nums[0], nums[1]))
}

fn parse_scroll(rest: &str) -> Result<Action, String> {
    let lower = rest.trim().to_ascii_lowercase();
    let mut parts = lower.split_whitespace();
    match parts.next() {
        Some("down") => Ok(Action::Scroll {
            dx: 0,
            dy: amount(parts.next()),
        }),
        Some("up") => Ok(Action::Scroll {
            dx: 0,
            dy: -amount(parts.next()),
        }),
        Some("right") => Ok(Action::Scroll {
            dx: amount(parts.next()),
            dy: 0,
        }),
        Some("left") => Ok(Action::Scroll {
            dx: -amount(parts.next()),
            dy: 0,
        }),
        _ => {
            let (dx, dy) = parse_two_ints(rest, "scroll")?;
            Ok(Action::Scroll { dx, dy })
        }
    }
}

fn amount(token: Option<&str>) -> i32 {
    token
        .and_then(|t| t.parse::<i32>().ok())
        .map(|n| n.abs())
        .filter(|n| *n > 0)
        .unwrap_or(SCROLL_STEP)
}

fn parse_wait(rest: &str) -> Result<Action, String> {
    let t = rest.trim().to_ascii_lowercase().replace(' ', "");
    if t.is_empty() {
        return Err("wait needs a duration, e.g. wait 500".to_string());
    }
    if let Some(secs) = t.strip_suffix('s').filter(|_| !t.ends_with("ms")) {
        if let Ok(n) = secs.parse::<f64>() {
            if n >= 0.0 {
                return Ok(Action::Wait {
                    ms: (n * 1000.0).round() as u64,
                });
            }
        }
        return Err(format!("wait duration not understood: {rest:?}"));
    }
    let digits = t.strip_suffix("ms").unwrap_or(&t);
    digits
        .parse::<u64>()
        .map(|ms| Action::Wait { ms })
        .map_err(|_| format!("wait needs milliseconds, e.g. wait 500, got: {rest:?}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trip_all_variants() {
        let actions = vec![
            Action::Click { x: 640, y: 360 },
            Action::Click { x: -1, y: -1 },
            Action::Type {
                text: "hello world".into(),
            },
            Action::Press {
                keys: "cmd+t".into(),
            },
            Action::Scroll {
                dx: 0,
                dy: SCROLL_STEP,
            },
            Action::Scroll {
                dx: 0,
                dy: -SCROLL_STEP,
            },
            Action::Scroll { dx: 3, dy: -7 },
            Action::Drag {
                from_x: 1,
                from_y: 2,
                to_x: 300,
                to_y: 400,
            },
            Action::OpenApp {
                name: "Calculator".into(),
            },
            Action::Wait { ms: 500 },
            Action::Say {
                text: "Done".into(),
            },
            Action::Screenshot,
        ];
        for a in actions {
            assert_eq!(
                Action::parse_line(&a.to_line()).unwrap(),
                a,
                "line: {}",
                a.to_line()
            );
        }
    }

    #[test]
    fn tolerant_parsing() {
        assert_eq!(
            Action::parse_line("  CLICK 640,360 ").unwrap(),
            Action::Click { x: 640, y: 360 }
        );
        assert_eq!(
            Action::parse_line("type \"Hello There\"").unwrap(),
            Action::Type {
                text: "Hello There".into()
            }
        );
        assert_eq!(
            Action::parse_line("press Command + T").unwrap(),
            Action::Press {
                keys: "cmd+t".into()
            }
        );
        assert_eq!(
            Action::parse_line("scroll down 9").unwrap(),
            Action::Scroll { dx: 0, dy: 9 }
        );
        assert_eq!(
            Action::parse_line("wait 2s").unwrap(),
            Action::Wait { ms: 2000 }
        );
        assert_eq!(
            Action::parse_line("wait 250ms").unwrap(),
            Action::Wait { ms: 250 }
        );
        assert_eq!(
            Action::parse_line("open Visual Studio Code").unwrap(),
            Action::OpenApp {
                name: "Visual Studio Code".into()
            }
        );
    }

    #[test]
    fn unknown_and_malformed_lines_error_with_reason() {
        for bad in [
            "",
            "# note",
            "teleport 1 2",
            "click 10",
            "type",
            "press",
            "wait soon",
            "drag 1 2 3",
            "screenshot now",
        ] {
            let err = Action::parse_line(bad).unwrap_err();
            assert!(!err.is_empty(), "empty reason for {bad:?}");
        }
        assert!(Action::parse_line("teleport 1 2")
            .unwrap_err()
            .contains("unknown action"));
    }
}
