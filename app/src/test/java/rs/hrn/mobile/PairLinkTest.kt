package rs.hrn.mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PairLinkTest {
    @Test
    fun qrUrlKeepsCodeInFragment() {
        val t = PairLink.parse("http://100.64.0.2:8787/#pair=ABCD-1234")!!
        assertEquals(PairTarget("http://100.64.0.2:8787", "ABCD-1234"), t)
        assertEquals("http://100.64.0.2:8787/#pair=ABCD-1234", t.loadUrl)
    }

    @Test
    fun deepLinkDecodesBaseAndCode() {
        val t = PairLink.parse("hrn://pair?u=https%3A%2F%2Fdemo.example%3A8443%2Fhrn%2F&c=XY12&fp=SHA256%3Aab")!!
        assertEquals(PairTarget("https://demo.example:8443/hrn", "XY12"), t)
    }

    @Test
    fun typedAddressDefaultsToHttpWithoutCode() {
        val t = PairLink.parse("  192.168.1.20:8787 ")!!
        assertEquals(PairTarget("http://192.168.1.20:8787", null), t)
        assertEquals("http://192.168.1.20:8787/", t.loadUrl)
    }

    @Test
    fun rejectsJunk() {
        assertNull(PairLink.parse(""))
        assertNull(PairLink.parse("ftp://host/x"))
        assertNull(PairLink.parse("hrn://other?u=http%3A%2F%2Fh"))
        assertNull(PairLink.parse("hrn://pair?c=only-code"))
    }

    @Test
    fun sameOriginTreatsDefaultPortsAsEqual() {
        val t = PairTarget("https://demo.example")
        assertTrue(t.sameOrigin("https://demo.example:443/api/info"))
        assertFalse(t.sameOrigin("http://demo.example/"))
        assertFalse(t.sameOrigin("https://evil.example/"))
    }
}
