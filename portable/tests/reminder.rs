#[cfg(not(feature = "unattended"))]
#[test] fn the_real_tests_need_a_flag() { panic!("Run `cargo test --features unattended`. Without it, the tests that pause real programs are skipped.") }
