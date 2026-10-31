import Foundation

/// How hard a word is to draw. Harder words earn guessers a bonus.
public enum SketchTier: Int, Codable, Sendable, Hashable, CaseIterable {
    case easy, medium, hard

    public var title: String {
        switch self {
        case .easy: return "Easy"
        case .medium: return "Medium"
        case .hard: return "Hard"
        }
    }

    /// Extra points for each guesser who gets a word of this tier.
    public var bonus: Int {
        switch self {
        case .easy: return 0
        case .medium: return 10
        case .hard: return 20
        }
    }
}

/// The word list: family-friendly things that can be drawn, no brands or characters.
public enum SketchWords {
    public static func words(_ tier: SketchTier) -> [String] {
        switch tier {
        case .easy: return easy
        case .medium: return medium
        case .hard: return hard
        }
    }

    public static var count: Int { easy.count + medium.count + hard.count }

    public static let easy: [String] = [
        "apple", "banana", "cat", "dog", "fish", "bird", "tree", "house", "sun", "moon",
        "star", "car", "boat", "ball", "hat", "shoe", "cake", "cup", "chair", "bed",
        "book", "clock", "door", "key", "flower", "cloud", "rain", "egg", "pizza", "cookie",
        "carrot", "duck", "frog", "pig", "cow", "horse", "snake", "spider", "bee", "ant",
        "mouse", "rabbit", "bear", "lion", "owl", "whale", "turtle", "crab", "snail", "kite",
        "drum", "guitar", "bell", "candle", "lamp", "spoon", "fork", "bowl", "glasses", "ring",
        "crown", "ghost", "robot", "rocket", "train", "bus", "bike", "plane", "truck", "ladder",
        "umbrella", "shirt", "sock", "glove", "scarf", "button", "leaf", "mushroom", "cactus", "grapes",
        "cherry", "lemon", "pear", "strawberry", "watermelon", "corn", "bread", "cheese", "donut", "ice cream",
        "lollipop", "sandwich", "heart", "smile", "eye", "nose", "hand", "foot", "ear", "tooth",
        "bone", "worm", "fox", "monkey", "sheep", "chicken", "goat", "shark", "octopus", "dolphin",
        "balloon", "gift", "box", "bag", "pencil", "crayon", "paintbrush", "scissors", "ruler", "phone",
        "computer", "television", "camera", "radio", "window", "table", "pillow", "blanket", "towel", "soap",
        "toothbrush", "comb", "mirror", "broom", "bucket", "shovel", "hammer", "nail", "saw", "rope",
        "flag", "tent", "map", "coin", "dice", "puzzle", "teddy bear", "doll", "yo-yo", "whistle",
        "trumpet", "piano", "violin", "microphone", "headphones", "baby", "king", "queen", "clown", "cowboy",
        "volcano", "rainbow", "snowman", "mountain", "beach", "island", "river", "lightning", "tornado", "fire",
    ]

    public static let medium: [String] = [
        "lighthouse", "castle", "pirate", "mermaid", "dragon", "unicorn", "wizard", "snowflake", "igloo", "campfire",
        "waterfall", "bridge", "windmill", "tractor", "helicopter", "submarine", "parachute", "skateboard", "roller skates", "trampoline",
        "swing", "slide", "sandcastle", "telescope", "microscope", "magnet", "battery", "light bulb", "hairbrush", "backpack",
        "suitcase", "wallet", "envelope", "mailbox", "calendar", "compass", "treasure chest", "anchor", "jellyfish", "starfish",
        "seahorse", "penguin", "flamingo", "peacock", "giraffe", "elephant", "kangaroo", "camel", "zebra", "hedgehog",
        "squirrel", "beaver", "raccoon", "bat", "butterfly", "caterpillar", "dinosaur", "scarecrow", "birthday cake", "popcorn",
        "pancakes", "hot dog", "spaghetti", "cupcake", "pineapple", "coconut", "avocado", "broccoli", "pumpkin", "teapot",
        "kettle", "toaster", "fridge", "oven", "blender", "vacuum cleaner", "washing machine", "sofa", "bathtub", "shower",
        "sink", "fireplace", "chimney", "fence", "garage", "swimming pool", "playground", "hammock", "picnic", "barbecue",
        "fishing rod", "bow and arrow", "shield", "knight", "astronaut", "alien", "planet", "comet", "satellite", "sunflower",
        "palm tree", "spider web", "beehive", "bird nest", "lantern", "fossil", "skeleton", "mummy", "vampire", "witch",
        "fairy", "genie", "superhero", "ninja", "chef", "doctor", "firefighter", "police officer", "farmer", "teacher",
        "lifeguard", "magician", "ballerina", "referee", "mail carrier", "pilot", "scuba diver", "train track", "traffic light", "stop sign",
        "hot air balloon", "ferris wheel", "roller coaster", "carousel", "circus tent", "snow globe", "piggy bank", "alarm clock", "hourglass", "sundial",
    ]

    public static let hard: [String] = [
        "homework", "traffic jam", "sunburn", "hiccups", "earthquake", "paper airplane", "message in a bottle", "shadow", "reflection", "daydream",
        "birthday party", "jack-in-the-box", "applause", "tug of war", "hide and seek", "juggling", "yawn", "sneeze", "brain freeze", "time travel",
        "haunted house", "high five", "thumb war", "piggyback ride", "snow day", "pillow fight", "family tree", "fairy tale", "sleepwalking", "bedtime story",
        "jet lag", "rush hour", "lost luggage", "road trip", "camping trip", "family photo", "group hug", "secret handshake", "tickle", "goosebumps",
        "stage fright", "tongue twister", "brainstorm", "bubble bath", "snowball fight", "treasure hunt", "magic trick", "lucky charm", "wishing well", "shooting star",
        "solar eclipse", "northern lights", "full moon", "heatwave", "rain dance", "sandstorm", "avalanche", "tidal wave", "quicksand", "whirlpool",
        "spring cleaning", "laundry day", "garage sale", "lemonade stand", "bake sale", "science fair", "talent show", "fire drill", "field trip", "first day of school",
        "night owl", "early bird", "couch potato", "bookworm", "copycat", "butterfingers", "sweet tooth", "cold feet", "pillow fort", "green thumb",
        "upside down", "inside out", "zigzag", "slow motion", "tiptoe", "somersault", "cartwheel", "handstand", "belly flop", "cannonball",
        "three-legged race", "photobomb", "selfie", "video call", "dance party", "hotel room", "sleepover", "recycling", "invisible", "bunk beds",
    ]
}
