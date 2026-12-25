#if DEBUG
import Foundation

/// Self-tests of the note after an update, run by `Vassy --selftest` together with the others.
enum NewsChecks {
    private static let log = """
    # What is new

    About this file.

    ## 1.12.1

    Updates say what is new.

    ## 1.12.0

    Vassy moves into the notch,
    and its icon goes.

    - A detail

    ## 1.11.1

    - Only a detail

    ## 1.11.0

    Today starts your day.
    """

    static var all: [(String, Bool)] {
        [
            ("newer version", News.isNewer("1.0.2", than: "1.0.1") && News.isNewer("1.1", than: "1.0.9")),
            ("same or older version", !News.isNewer("1.0.1", than: "1.0.1") && !News.isNewer("1.0", than: "1.0.1")),
            ("an update names the headline of its version", News.headlines(in: log, after: "1.12.0", upTo: "1.12.1") == ["Updates say what is new."]),
            ("skipped versions are named too, newest first, details are not",
             News.headlines(in: log, after: "1.11.0", upTo: "1.12.1") == ["Updates say what is new.", "Vassy moves into the notch, and its icon goes."]),
            ("versions after the running one are left out", News.headlines(in: log, after: "1.11.1", upTo: "1.12.0") == ["Vassy moves into the notch, and its icon goes."]),
            ("the note shows two headlines at most and says what a click does", {
                let body = News.note(in: log, after: "1.10.0", upTo: "1.12.1")
                return body == "Updates say what is new.\nVassy moves into the notch, and its icon goes.\nClick to see everything."
            }()),
            ("without a headline the note still leads to the list", News.note(in: "", after: "1.12.0", upTo: "1.12.1") == "Click to see what is new."),
        ]
    }
}
#endif
