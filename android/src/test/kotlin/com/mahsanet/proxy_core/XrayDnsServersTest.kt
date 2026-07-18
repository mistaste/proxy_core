package com.mahsanet.proxy_core

import org.junit.Assert.assertEquals
import org.junit.Test

class XrayDnsServersTest {
    @Test
    fun `reads selected numeric servers from xray config`() {
        val config = """
            {"dns":{"servers":["8.8.8.8","8.8.4.4"]}}
        """.trimIndent()

        assertEquals(listOf("8.8.8.8", "8.8.4.4"), XrayDnsServers.fromConfig(config))
    }

    @Test
    fun `accepts numeric address object and IPv6 entries`() {
        val config = """
            {"dns":{"servers":[
              {"address":"94.140.14.14","domains":["geosite:category-ads-all"]},
              "2001:4860:4860::8888"
            ]}}
        """.trimIndent()

        assertEquals(
            listOf("94.140.14.14", "2001:4860:4860:0:0:0:0:8888"),
            XrayDnsServers.fromConfig(config),
        )
    }

    @Test
    fun `deduplicates equivalent addresses`() {
        val config = """
            {"dns":{"servers":["2001:db8::1","2001:0db8:0:0:0:0:0:1"]}}
        """.trimIndent()

        assertEquals(
            listOf("2001:db8:0:0:0:0:0:1"),
            XrayDnsServers.fromConfig(config),
        )
    }

    @Test
    fun `falls back when config is missing or malformed`() {
        assertEquals(XrayDnsServers.fallbackServers, XrayDnsServers.fromConfig(null))
        assertEquals(XrayDnsServers.fallbackServers, XrayDnsServers.fromConfig("{}"))
        assertEquals(XrayDnsServers.fallbackServers, XrayDnsServers.fromConfig("not-json"))
    }

    @Test
    fun `falls back instead of resolving hostnames or urls`() {
        val hostConfig = """{"dns":{"servers":["dns.google"]}}"""
        val dohConfig = """{"dns":{"servers":["https://dns.google/dns-query"]}}"""

        assertEquals(XrayDnsServers.fallbackServers, XrayDnsServers.fromConfig(hostConfig))
        assertEquals(XrayDnsServers.fallbackServers, XrayDnsServers.fromConfig(dohConfig))
    }

    @Test
    fun `falls back on noncanonical or scoped address input`() {
        val leadingZero = """{"dns":{"servers":["008.008.008.008"]}}"""
        val scopedIpv6 = """{"dns":{"servers":["fe80::1%wlan0"]}}"""
        val whitespace = """{"dns":{"servers":[" 8.8.8.8"]}}"""

        assertEquals(XrayDnsServers.fallbackServers, XrayDnsServers.fromConfig(leadingZero))
        assertEquals(XrayDnsServers.fallbackServers, XrayDnsServers.fromConfig(scopedIpv6))
        assertEquals(XrayDnsServers.fallbackServers, XrayDnsServers.fromConfig(whitespace))
    }

    @Test
    fun `falls back if any server entry is unsafe`() {
        val config = """
            {"dns":{"servers":["8.8.8.8","attacker.example"]}}
        """.trimIndent()

        assertEquals(XrayDnsServers.fallbackServers, XrayDnsServers.fromConfig(config))
    }
}
