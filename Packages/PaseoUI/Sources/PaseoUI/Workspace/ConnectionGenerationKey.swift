/// A `.task(id:)` key that restarts a load when its input or the host's connection generation
/// changes. Kept as a value rather than an interpolated `String`, so evaluating `body` allocates
/// nothing just to compare the key.
struct ConnectionGenerationKey<Value: Equatable>: Equatable {
    let value: Value
    let generation: Int
}
