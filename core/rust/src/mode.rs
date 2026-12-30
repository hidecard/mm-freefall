//! How much freedom the agent has. The default is the safest mode:
//! a fresh install plans and shows, but never touches the screen
//! until the user deliberately raises the mode.

use crate::gate::Risk;

/// Execution mode, from least to most autonomous.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Mode {
    /// Plan only. Actions are printed/logged, never performed.
    #[default]
    DryRun,
    /// Show the user where to tap/click (highlight, arrow, spoken
    /// hint); the human performs every step.
    Guide,
    /// Perform safe steps in the background while the user watches;
    /// anything the gate marks Confirm stops and asks first.
    Background,
    /// Full driving: perform steps, still stopping for gate Confirm
    /// and never performing gate Refuse.
    Drive,
}

impl Mode {
    pub fn as_str(&self) -> &'static str {
        match self {
            Mode::DryRun => "dry-run",
            Mode::Guide => "guide",
            Mode::Background => "background",
            Mode::Drive => "drive",
        }
    }

    pub fn parse(s: &str) -> Option<Mode> {
        match s.trim().to_ascii_lowercase().replace('_', "-").as_str() {
            "dry-run" | "dryrun" | "dry" => Some(Mode::DryRun),
            "guide" => Some(Mode::Guide),
            "background" | "bg" => Some(Mode::Background),
            "drive" | "driving" | "auto" => Some(Mode::Drive),
            _ => None,
        }
    }

    /// May this mode perform actions at all?
    pub fn can_execute(&self) -> bool {
        matches!(self, Mode::Background | Mode::Drive)
    }

    /// May an action with this gate risk be performed in this mode,
    /// given whether the user has explicitly confirmed this step?
    /// Refuse is never performable, in any mode, confirmed or not.
    pub fn allows(&self, risk: Risk, user_confirmed: bool) -> bool {
        if !self.can_execute() {
            return false;
        }
        match risk {
            Risk::Safe => true,
            Risk::Confirm => user_confirmed,
            Risk::Refuse => false,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_background_and_drive_execute() {
        assert!(!Mode::DryRun.can_execute());
        assert!(!Mode::Guide.can_execute());
        assert!(Mode::Background.can_execute());
        assert!(Mode::Drive.can_execute());
        assert_eq!(Mode::default(), Mode::DryRun);
    }

    #[test]
    fn refuse_never_allowed_confirm_needs_user() {
        for mode in [Mode::DryRun, Mode::Guide, Mode::Background, Mode::Drive] {
            assert!(!mode.allows(Risk::Refuse, true), "{mode:?} must refuse");
        }
        assert!(Mode::Drive.allows(Risk::Safe, false));
        assert!(!Mode::Drive.allows(Risk::Confirm, false));
        assert!(Mode::Drive.allows(Risk::Confirm, true));
        assert!(!Mode::Guide.allows(Risk::Safe, true));
    }

    #[test]
    fn parse_names() {
        assert_eq!(Mode::parse("Dry_Run"), Some(Mode::DryRun));
        assert_eq!(Mode::parse("drive"), Some(Mode::Drive));
        assert_eq!(Mode::parse("yolo"), None);
    }
}
