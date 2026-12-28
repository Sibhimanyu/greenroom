// Lets Swift see the C ABI of the pairing library (Lab/Agent/pairing-ffi/include/labpairing.h): SPAKE2 over Ed25519 and the
// confirmation MACs, the same Rust code the agent runs. Linked from Lab/Agent/target/universal/liblabpairing.a
// (Lab/Agent/pairing-ffi/build-universal.sh; Lab/scripts/check.sh builds it when it is missing or older than its sources).
#include "labpairing.h"

// Core ML calls that cannot take the app down with them (LabGazeNet).
#include "LabCoreMLGuard.h"
