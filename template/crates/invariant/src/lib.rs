//! For values that only a mistake in this program could make missing or too big.
//!
//! `unwrap`, `expect` and indexing are lint errors. Handling such a miss quietly instead (`if let
//! Some`, `unwrap_or_default`) hides the mistake: the program goes on with a wrong result. These
//! functions stop the program with a message, at the line that called them.
//!
//! Not for data from outside (return an error) or for a value that is allowed to be absent (handle
//! the `None`).
//!
//! ```
//! use invariant::{Must as _, item};
//! let days = ["mon", "tue"];
//! assert_eq!(item(&days, 1), &"tue");
//! assert_eq!(days.iter().position(|d| *d == "mon").must("monday is in the table above"), 0);
//! ```

/// Takes the value out of an [`Option`] that this program made sure is filled.
pub trait Must<T> {
    /// The value. `why` says what guarantees it, for the person who reads the crash.
    ///
    /// # Panics
    /// When there is no value.
    #[track_caller]
    fn must(self, why: &str) -> T;
}

impl<T> Must<T> for Option<T> {
    #[track_caller]
    fn must(self, why: &str) -> T {
        let Some(value) = self else { stop(&format!("bug: no value, although {why}")) };
        value
    }
}

/// `list[index]`, for an index this program computed.
///
/// # Panics
/// When `index` is past the end.
#[track_caller]
#[must_use]
pub fn item<T>(list: &[T], index: usize) -> &T {
    let Some(found) = list.get(index) else { past_end(index, list.len()) };
    found
}

/// `&mut list[index]`, for an index this program computed.
///
/// # Panics
/// When `index` is past the end.
#[track_caller]
#[must_use]
pub fn item_mut<T>(list: &mut [T], index: usize) -> &mut T {
    let len = list.len();
    let Some(found) = list.get_mut(index) else { past_end(index, len) };
    found
}

/// `number` in another integer type, when an earlier check already limits its size.
///
/// # Panics
/// When it does not fit.
#[track_caller]
#[must_use]
pub fn fit<Source, Target: TryFrom<Source>>(number: Source) -> Target {
    Target::try_from(number).ok().must("an earlier check limits this number")
}

#[track_caller]
fn past_end(index: usize, len: usize) -> ! {
    stop(&format!("bug: index {index} in a list of {len}"))
}

/// Panics with `message`. An assertion is the one form the lints leave open, so this crate needs no
/// exception from them. `message` is never empty; if it were, the program would still stop.
#[track_caller]
fn stop(message: &str) -> ! {
    assert!(message.is_empty(), "{message}");
    std::process::abort()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn values_that_are_there_come_back() {
        let mut list = [1, 2, 3];
        *item_mut(&mut list, 2) = 30;
        assert_eq!((item(&list, 0), item(&list, 2)), (&1, &30));
        assert_eq!(Some(7).must("it is written here"), 7);
        assert_eq!(fit::<usize, u8>(255), 255);
    }

    #[test]
    #[should_panic(expected = "bug: no value, although the table lists it")]
    fn a_missing_value_says_what_guaranteed_it() {
        None::<u8>.must("the table lists it");
    }

    #[test]
    #[should_panic(expected = "bug: index 3 in a list of 3")]
    fn reading_past_the_end_stops() {
        assert_eq!(item(&[1, 2, 3], 3), &0);
    }

    #[test]
    #[should_panic(expected = "bug: index 3 in a list of 3")]
    fn writing_past_the_end_stops() {
        *item_mut(&mut [1, 2, 3], 3) = 0;
    }

    #[test]
    #[should_panic(expected = "an earlier check limits this number")]
    fn a_number_that_does_not_fit_stops() {
        assert_eq!(fit::<usize, u8>(256), 0);
    }

    #[test]
    fn the_crash_names_the_line_that_asked() {
        use std::sync::{Arc, Mutex};
        let seen = Arc::new(Mutex::new(0));
        let line = Arc::clone(&seen);
        let caught = std::thread::Builder::new()
            .name("asks".to_owned())
            .spawn(move || {
                let before = std::panic::take_hook();
                std::panic::set_hook(Box::new(move |info| {
                    if std::thread::current().name() == Some("asks") {
                        *line.lock().unwrap() = info.location().unwrap().line();
                    } else {
                        before(info);
                    }
                }));
                assert_eq!(item(&[0_u8], 1), &0);
            })
            .unwrap()
            .join();
        assert!(caught.is_err());
        let asked = include_str!("lib.rs")
            .lines()
            .position(|l| l.trim() == "assert_eq!(item(&[0_u8], 1), &0);");
        assert_eq!(Some(*seen.lock().unwrap() as usize), asked.map(|i| i + 1));
    }
}
