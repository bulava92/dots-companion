import AppKit

@MainActor
enum PetGameSounds {
    static func move() { play("Tink", volume: 0.4) }
    static func miss() { play("Pop", volume: 0.4) }
    static func hit() { play("Morse", volume: 0.45) }
    static func sunk() { play("Submarine", volume: 0.45) }
    static func win() { play("Glass", volume: 0.45) }
    static func lose() { play("Basso", volume: 0.4) }
    static func draw() { play("Purr", volume: 0.4) }
    static func spin() { play("Tink", volume: 0.38) }

    private static func play(_ name: String, volume: Float) {
        guard !isDNDActive(until: UserDefaults.standard.double(forKey: dndUntilKey)) else { return }
        guard let sound = NSSound(named: NSSound.Name(name)) else { return }
        sound.volume = volume
        sound.play()
    }
}
