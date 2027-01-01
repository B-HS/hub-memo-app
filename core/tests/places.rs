use memo_core::{Body, BodyPoint};

/// `가나😀다 hello`, a line break and `둘째`, written by Yjs, and the same with `앞 ` before it.
const TEXT: &str = "01070700070104626f6479030970617261677261706807000700060400070113eab080eb8298f09f9880eb8ba42068656c6c6f870701030968617264427265616b87070d060400070e06eb9198eca7b828000700026964017702703100";
const LONGER: &str = "01080700070104626f6479030970617261677261706807000700060400070113eab080eb8298f09f9880eb8ba42068656c6c6f870701030968617264427265616b87070d060400070e06eb9198eca7b828000700026964017702703144070204ec959e2000";

fn bytes(hex: &str) -> Vec<u8> {
    (0..hex.len())
        .step_by(2)
        .map(|at| u8::from_str_radix(&hex[at..at + 2], 16).unwrap())
        .collect()
}

fn at(body: &Body, at: u32) -> BodyPoint {
    BodyPoint {
        key: body.lines()[0].key.clone(),
        at,
    }
}

/// The place before `다`, the end of the first text and the middle of the second one, as Yjs writes them.
const PLACES: [(&str, u32); 3] = [("00070600", 4), ("02070100", 11), ("00071000", 13)];

#[test]
fn places_are_those_of_the_web() {
    let body = Body::open(vec![bytes(TEXT)]).unwrap();
    for (place, units) in PLACES {
        assert_eq!(body.place(at(&body, units)), Some(bytes(place)));
        assert_eq!(body.find_place(bytes(place)), Some(at(&body, units)));
    }
}

#[test]
fn a_place_stays_at_its_letters() {
    let body = Body::open(vec![bytes(TEXT)]).unwrap();
    body.apply(bytes(LONGER)).unwrap();
    for (place, units) in PLACES {
        assert_eq!(body.find_place(bytes(place)), Some(at(&body, units + 2)));
    }
    assert_eq!(body.find_place(vec![9]), None);
}
