/// The signs of Markdown that nobody writes by chance.
public enum MarkdownSigns {
    public static func isIn(_ text: String) -> Bool {
        text.contains(/(?m)^#{1,6}[ \t]+\S|^[ \t]*[-*+][ \t]+\S|^[ \t]*\d{1,3}[.)][ \t]+\S|^>[ \t]?\S|^```/)
            || text.contains(/(?m)^\|?[ \t]*:?-{3,}:?[ \t]*\||^(?:-{3,}|\*{3,}|_{3,})[ \t]*$/)
            || text.contains(/\*\*\S(?:[^\n]*?\S)?\*\*|~~\S(?:[^\n]*?\S)?~~|`[^`\n]+`|\[[^\]\n]+\]\([^)\s]+\)/)
    }
}
