package com.mahsanet.proxy_core

import java.net.InetAddress
import java.net.Inet6Address
import org.json.JSONObject

/**
 * Extracts numeric DNS server addresses from an Xray JSON configuration.
 *
 * Host names and URL-based DNS endpoints are intentionally rejected: Android's
 * VpnService.Builder accepts numeric addresses and must never trigger name
 * resolution while the VPN interface is being created.
 */
internal object XrayDnsServers {
    private const val MAX_CONFIG_LENGTH = 512 * 1024
    private const val MAX_DNS_SERVERS = 8

    val fallbackServers: List<String> = listOf(
        "1.1.1.1",
        "1.0.0.1",
        "2606:4700:4700::1111",
        "2606:4700:4700::1001",
    )

    fun fromConfig(configJson: String?): List<String> {
        if (configJson.isNullOrBlank() || configJson.length > MAX_CONFIG_LENGTH) {
            return fallbackServers
        }

        return try {
            val root = JSONObject(configJson)
            val servers = root.optJSONObject("dns")?.optJSONArray("servers")
                ?: return fallbackServers
            if (servers.length() !in 1..MAX_DNS_SERVERS) {
                return fallbackServers
            }

            val candidates = ArrayList<String>(servers.length())
            for (index in 0 until servers.length()) {
                val entry = servers.opt(index)
                val candidate = when (entry) {
                    is String -> entry
                    is JSONObject -> entry.opt("address") as? String
                    else -> null
                } ?: return fallbackServers
                candidates.add(candidate)
            }
            sanitize(candidates)
        } catch (_: Exception) {
            fallbackServers
        }
    }

    /** Revalidates values received by the service before passing them to Builder. */
    fun sanitize(candidates: List<String>?): List<String> {
        if (candidates.isNullOrEmpty() || candidates.size > MAX_DNS_SERVERS) {
            return fallbackServers
        }

        val normalized = LinkedHashSet<String>(candidates.size)
        for (candidate in candidates) {
            val address = normalizeIpLiteral(candidate) ?: return fallbackServers
            normalized.add(address)
        }
        return normalized.toList().ifEmpty { fallbackServers }
    }

    private fun normalizeIpLiteral(value: String): String? {
        if (value.isEmpty() || value != value.trim()) return null
        return normalizeIpv4(value) ?: normalizeIpv6(value)
    }

    private fun normalizeIpv4(value: String): String? {
        val octets = value.split('.')
        if (octets.size != 4) return null

        val normalized = ArrayList<String>(4)
        for (octet in octets) {
            if (octet.isEmpty() || octet.length > 3 ||
                (octet.length > 1 && octet.startsWith('0')) ||
                octet.any { !it.isDigit() }
            ) {
                return null
            }
            val number = octet.toIntOrNull()?.takeIf { it in 0..255 } ?: return null
            normalized.add(number.toString())
        }
        return normalized.joinToString(".")
    }

    private fun normalizeIpv6(value: String): String? {
        if (!value.contains(':') || value.length > 45 ||
            value.any { it !in "0123456789abcdefABCDEF:." }
        ) {
            return null
        }

        val expandedIpv4 = expandIpv4Tail(value) ?: return null
        val compressionIndex = expandedIpv4.indexOf("::")
        if (compressionIndex >= 0 && compressionIndex != expandedIpv4.lastIndexOf("::")) {
            return null
        }

        val groups = if (compressionIndex >= 0) {
            val left = parseHexGroups(expandedIpv4.substring(0, compressionIndex)) ?: return null
            val right = parseHexGroups(expandedIpv4.substring(compressionIndex + 2)) ?: return null
            val zeroCount = 8 - left.size - right.size
            if (zeroCount < 1) return null
            left + List(zeroCount) { 0 } + right
        } else {
            val parsed = parseHexGroups(expandedIpv4) ?: return null
            if (parsed.size != 8) return null
            parsed
        }

        if (groups.size != 8) return null
        val bytes = ByteArray(16)
        groups.forEachIndexed { index, group ->
            bytes[index * 2] = (group ushr 8).toByte()
            bytes[index * 2 + 1] = group.toByte()
        }
        val address = InetAddress.getByAddress(bytes)
        return (address as? Inet6Address)?.hostAddress
    }

    private fun expandIpv4Tail(value: String): String? {
        if (!value.contains('.')) return value
        val lastColon = value.lastIndexOf(':')
        if (lastColon < 0 || lastColon == value.lastIndex) return null
        val ipv4 = normalizeIpv4(value.substring(lastColon + 1)) ?: return null
        val octets = ipv4.split('.').map { it.toInt() }
        val high = (octets[0] shl 8) or octets[1]
        val low = (octets[2] shl 8) or octets[3]
        return value.substring(0, lastColon + 1) +
            high.toString(16) + ":" + low.toString(16)
    }

    private fun parseHexGroups(value: String): List<Int>? {
        if (value.isEmpty()) return emptyList()
        val tokens = value.split(':')
        if (tokens.any { token ->
                token.isEmpty() || token.length > 4 ||
                    token.any { it !in "0123456789abcdefABCDEF" }
            }
        ) {
            return null
        }
        return tokens.map { it.toInt(16) }
    }
}
