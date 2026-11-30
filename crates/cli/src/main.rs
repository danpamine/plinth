//! Command-line adapter for plinth.
//!
//! The command line is delivered by later issues; this binary exists to
//! establish the hexagonal boundary documented in ADR-001.

use std::process::ExitCode;

fn run() -> ExitCode {
    ExitCode::SUCCESS
}

fn main() -> ExitCode {
    run()
}

#[cfg(test)]
mod tests {
    use std::process::ExitCode;

    #[test]
    fn binary_starts() {
        assert_eq!(super::run(), ExitCode::SUCCESS);
        assert_eq!(super::main(), ExitCode::SUCCESS);
    }
}
