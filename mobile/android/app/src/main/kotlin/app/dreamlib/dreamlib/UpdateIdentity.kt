package app.dreamlib.dreamlib

/** Update requests may address this app only. Multiple APK signers are a set. */
internal data class UpdateIdentity(
    val applicationId: String,
    val version: String?,
    val build: Long,
    val signers: Set<String>
) {
    fun rejection(installed: UpdateIdentity, target: String): String? = when {
        applicationId != installed.applicationId -> "invalid"
        signers.isEmpty() || signers != installed.signers -> "signature"
        version != target || build <= installed.build -> "version"
        else -> null
    }

    companion object {
        private val stable = Regex("""[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}""")

        fun validRequest(version: String?, bytes: Long?): Boolean =
            version != null && stable.matches(version) && bytes != null &&
                bytes in 1L..(512L * 1024 * 1024)
    }
}
