/// Immediate commands only. Never queue a gesture for delivery to a future card.
enum GlanceCommand: String {
    case show, previous, next, dismiss
}
