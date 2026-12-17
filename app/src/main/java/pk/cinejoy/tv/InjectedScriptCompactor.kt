package pk.cinejoy.tv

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

    fun isSafeToCompact(script: String): Boolean {
        if (script.indexOf('`') >= 0) {
            return false
        }
        return script.lineSequence().none { it.trimEnd().endsWith("\\") }
    }
}
