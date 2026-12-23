package com.nuvio.app.features.plugins

private const val BLOCK = 16

/**
 * AES-GCM (NIST SP 800-38D) without additional data and with a 16-byte tag, built on plain AES.
 *
 * Apple's C functions for GCM are private, and App Store Connect rejects apps that use them.
 *
 * @param encryptBlocks encrypts whole 16-byte blocks independently with the AES key.
 */
internal class PluginAesGcm(private val encryptBlocks: (ByteArray) -> ByteArray) {
    private val hashKey = encryptBlocks(ByteArray(BLOCK))
    private val hashKeyHigh = hashKey.longAt(0)
    private val hashKeyLow = hashKey.longAt(8)

    /** Returns the ciphertext followed by the tag. */
    fun encrypt(iv: ByteArray, plaintext: ByteArray): ByteArray {
        val start = startCounter(iv)
        val ciphertext = applyKeyStream(start, plaintext)
        return ciphertext + tag(start, ciphertext)
    }

    /** Takes the ciphertext followed by the tag, and fails if the tag doesn't match. */
    fun decrypt(iv: ByteArray, data: ByteArray): ByteArray {
        require(data.size >= BLOCK) { "Data too short for GCM decryption" }
        val ciphertext = data.copyOf(data.size - BLOCK)
        val start = startCounter(iv)
        val expected = tag(start, ciphertext)
        var difference = 0
        for (i in 0 until BLOCK) {
            difference = difference or (expected[i].toInt() xor data[ciphertext.size + i].toInt())
        }
        if (difference != 0) error("AES-GCM tag verification failed")
        return applyKeyStream(start, ciphertext)
    }

    private fun startCounter(iv: ByteArray): ByteArray =
        if (iv.size == 12) {
            iv.copyOf(BLOCK).also { it[BLOCK - 1] = 1 }
        } else {
            hash(iv, 0L, iv.size * 8L)
        }

    private fun tag(start: ByteArray, ciphertext: ByteArray): ByteArray {
        val mask = encryptBlocks(start)
        val hash = hash(ciphertext, 0L, ciphertext.size * 8L)
        return ByteArray(BLOCK) { (hash[it].toInt() xor mask[it].toInt()).toByte() }
    }

    private fun applyKeyStream(start: ByteArray, input: ByteArray): ByteArray {
        if (input.isEmpty()) return ByteArray(0)
        val blocks = (input.size + BLOCK - 1) / BLOCK
        val counters = ByteArray(blocks * BLOCK)
        var counter = start.longAt(8).toInt()
        for (block in 0 until blocks) {
            counter++
            val offset = block * BLOCK
            start.copyInto(counters, offset, 0, 12)
            for (i in 0 until 4) {
                counters[offset + 12 + i] = (counter ushr (24 - 8 * i)).toByte()
            }
        }
        val keyStream = encryptBlocks(counters)
        return ByteArray(input.size) { (input[it].toInt() xor keyStream[it].toInt()).toByte() }
    }

    /** GHASH of the data, padded with zeros to whole blocks, and a final block with two lengths. */
    private fun hash(data: ByteArray, firstLength: Long, secondLength: Long): ByteArray {
        var high = 0L
        var low = 0L

        fun mix(nextHigh: Long, nextLow: Long) {
            val x = high xor nextHigh
            val y = low xor nextLow
            var productHigh = 0L
            var productLow = 0L
            var v = hashKeyHigh
            var w = hashKeyLow
            for (bit in 0 until 128) {
                val set = if (bit < 64) (x ushr (63 - bit)) and 1L else (y ushr (127 - bit)) and 1L
                productHigh = productHigh xor (v and -set)
                productLow = productLow xor (w and -set)
                val carry = w and 1L
                w = (w ushr 1) or (v shl 63)
                v = (v ushr 1) xor (-carry and (0xE1L shl 56))
            }
            high = productHigh
            low = productLow
        }

        val padded = if (data.size % BLOCK == 0) data else data.copyOf((data.size / BLOCK + 1) * BLOCK)
        for (offset in padded.indices step BLOCK) {
            mix(padded.longAt(offset), padded.longAt(offset + 8))
        }
        mix(firstLength, secondLength)
        return ByteArray(BLOCK) { i ->
            (if (i < 8) high ushr (56 - 8 * i) else low ushr (120 - 8 * i)).toByte()
        }
    }

    private fun ByteArray.longAt(offset: Int): Long {
        var value = 0L
        for (i in 0 until 8) value = (value shl 8) or (this[offset + i].toLong() and 0xFF)
        return value
    }
}
