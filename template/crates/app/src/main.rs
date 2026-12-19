//! The application.

use std::io::Write as _;

fn main() -> std::io::Result<()> {
    writeln!(std::io::stdout(), "log filter: {}", config::log_filter())
}
