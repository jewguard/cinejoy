package pk.cinejoy.tv

/**
 * Shrinks the injected page scripts once, when they are first built.
 *
 * Only layout is removed: leading and trailing spaces on each line, blank lines and
 * lines that are nothing but a // comment. Line breaks stay, so JavaScript's automatic
 * semicolon insertion sees the same statements. The scripts contain no template
 * literals or line continuations (a unit test checks this), so no string spans lines
 * and no string content is touched.
 */
object InjectedScriptCompactor {

    fun compact(script: String): String {
        val out = StringBuilder(script.length)
        for (rawLine in script.lineSequence()) {
            val line = rawLine.trim()
            if (line.isEmpty() || line.startsWith("//")) {
                continue
            }
            out.append(line).append('\n')
        }
        return out.toString()
    }

    /** True when [script] has nothing that would make line-based compaction unsafe. */
    fun isSafeToCompact(script: String): Boolean {
        if (script.indexOf('`') >= 0) {
            return false
        }
        return script.lineSequence().none { it.trimEnd().endsWith("\\") }
    }
}
