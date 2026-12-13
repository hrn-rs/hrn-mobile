package rs.hrn.mobile

import java.net.URI
import java.net.URLDecoder

/** A host to open and, when pairing, the one-time code to hand to the PWA. */
data class PairTarget(val base: String, val code: String? = null) {
    /** URL the WebView loads; the code stays in the fragment so it never reaches the host's logs. */
    val loadUrl: String
        get() = if (code == null) "$base/" else "$base/#pair=$code"

    fun sameOrigin(url: String): Boolean = origin(url) == origin(base)
}

object PairLink {
    /**
     * Accepts the pairing QR (`http://host:port/#pair=CODE`), the deep link
     * (`hrn://pair?u=<base>&c=<code>`) or a typed address (`100.64.0.2:8787`).
     */
    fun parse(raw: String): PairTarget? {
        val text = raw.trim()
        if (text.isEmpty()) return null
        if (text.startsWith("hrn://", ignoreCase = true)) return parseDeepLink(text)
        val withScheme = if ("://" in text) text else "http://$text"
        val hashAt = withScheme.indexOf('#')
        val beforeHash = if (hashAt >= 0) withScheme.substring(0, hashAt) else withScheme
        val fragment = if (hashAt >= 0) withScheme.substring(hashAt + 1) else ""
        val base = normalizeBase(beforeHash) ?: return null
        val code = fragment.split('&')
            .firstOrNull { it.startsWith("pair=") }
            ?.removePrefix("pair=")
            ?.let { decode(it) }
            ?.takeIf { it.isNotBlank() }
        return PairTarget(base, code)
    }

    private fun parseDeepLink(text: String): PairTarget? {
        val uri = runCatching { URI(text) }.getOrNull() ?: return null
        if (!uri.host.equals("pair", ignoreCase = true)) return null
        val params = (uri.rawQuery ?: "").split('&')
            .filter { '=' in it }
            .associate { it.substringBefore('=') to decode(it.substringAfter('=')) }
        val base = params["u"]?.let { normalizeBase(it) } ?: return null
        return PairTarget(base, params["c"]?.takeIf { it.isNotBlank() })
    }

    private fun normalizeBase(raw: String): String? {
        val uri = runCatching { URI(raw.trim()) }.getOrNull() ?: return null
        val scheme = uri.scheme?.lowercase() ?: return null
        if (scheme != "http" && scheme != "https") return null
        val host = uri.host ?: return null
        val port = if (uri.port >= 0) ":${uri.port}" else ""
        val path = (uri.rawPath ?: "").trimEnd('/')
        val shownHost = if (':' in host && !host.startsWith("[")) "[$host]" else host
        return "$scheme://$shownHost$port$path"
    }

    private fun decode(s: String): String = URLDecoder.decode(s, Charsets.UTF_8)
}

private fun origin(url: String): String? {
    val uri = runCatching { URI(url) }.getOrNull() ?: return null
    val scheme = uri.scheme?.lowercase() ?: return null
    val port = when {
        uri.port >= 0 -> uri.port
        scheme == "https" -> 443
        else -> 80
    }
    return "$scheme://${uri.host?.lowercase()}:$port"
}
