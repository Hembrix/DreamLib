package app.dreamlib.dreamlib

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class UpdateIdentityTest {
    private val current = UpdateIdentity("app.dreamlib.dreamlib", "0.8.0", 5008, setOf("A"))
    private val patch = current.copy(version = "0.9.0", build = 5009)

    @Test fun acceptsOnlyNewerBuildWithMatchingReleaseAndAppId() {
        assertNull(patch.rejection(current, "0.9.0"))
        assertEquals("invalid", patch.copy(applicationId = "other").rejection(current, "0.9.0"))
        assertEquals("version", patch.rejection(current, "0.9.1"))
        assertEquals("version", patch.copy(build = 5008).rejection(current, "0.9.0"))
        assertEquals("version", patch.copy(build = 5007).rejection(current, "0.9.0"))
    }

    @Test fun rejectsUnsignedApksAndUnexpectedCertificateSets() {
        for (signers in listOf(emptySet(), setOf("B"), setOf("A", "B"))) {
            assertEquals("signature", patch.copy(signers = signers).rejection(current, "0.9.0"))
        }
        assertNull(patch.copy(signers = setOf("A", "B"))
            .rejection(current.copy(signers = setOf("B", "A")), "0.9.0"))
    }

    @Test fun rejectsPathsAndUnboundedSizesBeforeUsingCache() {
        assertTrue(UpdateIdentity.validRequest("0.9.0", 61278948))
        for (version in listOf(null, "dev", "../0.9.0", "1.2.3.apk", "1.0", "0.9.0\n")) {
            assertFalse(UpdateIdentity.validRequest(version, 1))
        }
        for (size in listOf(null, 0L, -1L, 512L * 1024 * 1024 + 1)) {
            assertFalse(UpdateIdentity.validRequest("0.9.0", size))
        }
    }
}
