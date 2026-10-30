import Foundation
import GameCore

extension MemoryMatch {
    /// A set of pictures for one game. Every theme has at least 15 distinct SF Symbols (the biggest grid needs 15
    /// pairs). The icon is public, so it is never one of the faces (it must not hint at a hidden card), and no face
    /// name contains another face name or the icon, so a hidden picture can't be found inside the public view's JSON.
    public struct Theme: Sendable, Hashable {
        public var name: String
        /// SF Symbol shown next to the theme name.
        public var icon: String
        /// SF Symbol names, one per pair.
        public var faces: [String]
        /// A spoken name per face ("cat"), for announcements and VoiceOver.
        public var faceNames: [String: String]

        init(name: String, icon: String, faces: KeyValuePairs<String, String>) {
            self.name = name
            self.icon = icon
            self.faces = faces.map(\.key)
            self.faceNames = Dictionary(faces.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        }
    }

    /// The most pairs any grid needs (30 cards).
    public static let maxPairs = 15

    /// Picked by the game's RNG at the start of each match.
    public static let themes: [Theme] = [
        Theme(name: "Nature", icon: "mountain.2.fill", faces: [
            "cat.fill": "cat", "dog.fill": "dog", "hare.fill": "rabbit", "tortoise.fill": "tortoise",
            "bird.fill": "bird", "fish.fill": "fish", "lizard.fill": "lizard", "ladybug.fill": "ladybug",
            "ant.fill": "ant", "teddybear.fill": "teddy bear", "fossil.shell.fill": "shell", "leaf.fill": "leaf",
            "tree.fill": "tree", "camera.macro": "flower", "carrot.fill": "carrot", "pawprint.fill": "paw print",
        ]),
        Theme(name: "Weather", icon: "cloud.sun.fill", faces: [
            "sun.max.fill": "sun", "moon.fill": "moon", "star.fill": "star", "cloud.fill": "cloud",
            "cloud.rain.fill": "rain cloud", "cloud.bolt.fill": "thunder cloud", "snowflake": "snowflake",
            "tornado": "tornado", "rainbow": "rainbow", "umbrella.fill": "umbrella", "wind": "wind",
            "drop.fill": "raindrop", "flame.fill": "flame", "sparkles": "sparkles", "hurricane": "hurricane",
            "sunrise.fill": "sunrise",
        ]),
        Theme(name: "Sports", icon: "trophy.fill", faces: [
            "soccerball": "soccer ball", "basketball.fill": "basketball", "football.fill": "football",
            "baseball.fill": "baseball", "tennisball.fill": "tennis ball", "volleyball.fill": "volleyball",
            "hockey.puck.fill": "hockey puck", "tennis.racket": "racket", "cricket.ball.fill": "cricket ball",
            "figure.run": "runner", "figure.skiing.downhill": "skier", "skateboard.fill": "skateboard",
            "dumbbell.fill": "dumbbell", "medal.fill": "medal", "sportscourt.fill": "court",
            "flag.checkered": "finish flag",
        ]),
        Theme(name: "Things That Go", icon: "road.lanes", faces: [
            "car.fill": "car", "bus.fill": "bus", "tram.fill": "tram", "airplane": "airplane", "bicycle": "bicycle",
            "sailboat.fill": "sailboat", "ferry.fill": "ferry", "truck.box.fill": "truck", "scooter": "scooter",
            "motorcycle.fill": "motorcycle", "train.side.front.car": "train", "stroller.fill": "stroller",
            "fuelpump.fill": "fuel pump", "steeringwheel": "steering wheel", "parkingsign": "parking sign",
            "box.truck.fill": "van",
        ]),
        Theme(name: "Party Time", icon: "party.popper.fill", faces: [
            "music.note": "music note", "guitars.fill": "guitar", "pianokeys": "piano", "headphones": "headphones",
            "mic.fill": "microphone", "gamecontroller.fill": "game controller", "dice.fill": "dice",
            "puzzlepiece.fill": "puzzle piece", "balloon.fill": "balloon", "birthday.cake.fill": "cake",
            "gift.fill": "present", "theatermasks.fill": "masks", "paintbrush.fill": "paintbrush",
            "camera.fill": "camera", "popcorn.fill": "popcorn", "crown.fill": "crown",
        ]),
        Theme(name: "Shapes", icon: "square.on.circle", faces: [
            "circle.fill": "circle", "square.fill": "square", "triangle.fill": "triangle", "diamond.fill": "diamond",
            "heart.fill": "heart", "star.fill": "star", "hexagon.fill": "hexagon", "pentagon.fill": "pentagon",
            "octagon.fill": "octagon", "seal.fill": "seal", "shield.fill": "shield", "capsule.fill": "capsule",
            "bolt.fill": "lightning bolt", "flag.fill": "flag", "bell.fill": "bell", "suit.club.fill": "club",
        ]),
        Theme(name: "At Home", icon: "house.fill", faces: [
            "lamp.desk.fill": "lamp", "bed.double.fill": "bed", "sofa.fill": "sofa", "chair.fill": "chair",
            "cup.and.saucer.fill": "cup", "fork.knife": "fork and knife", "key.fill": "key", "lock.fill": "lock",
            "lightbulb.fill": "light bulb", "scissors": "scissors", "pencil": "pencil", "book.fill": "book",
            "alarm.fill": "alarm clock", "bathtub.fill": "bathtub", "tshirt.fill": "T-shirt",
            "backpack.fill": "backpack",
        ]),
    ]

    /// The spoken name of a picture ("cat"), or a name made from the symbol if no theme knows it.
    public static func pictureName(_ symbol: String) -> String {
        for theme in themes { if let name = theme.faceNames[symbol] { return name } }
        return PlayerAvatar.spokenName(symbol)
    }

    /// Columns × rows for a player count, laid out for a portrait phone:
    /// 1–2 players 4 × 4 (8 pairs), 3–4 players 4 × 5 (10 pairs), 5–6 players 5 × 6 (15 pairs).
    public static func gridSize(forPlayerCount count: Int) -> (columns: Int, rows: Int) {
        switch count {
        case ...2: return (4, 4)
        case 3...4: return (4, 5)
        default: return (5, 6)
        }
    }
}
