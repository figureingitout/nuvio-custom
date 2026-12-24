package com.nuvio.app.features.servers

import platform.Foundation.NSNotificationCenter

// Observed by ServerWebPresenter.swift, which must use the same names.
private const val openServerWebPageNotification = "NuvioOpenServerWebPage"

internal actual fun presentServerWebPage(page: ServerWebPage): Boolean {
    val userInfo = mutableMapOf<Any?, Any?>(
        "url" to page.url,
        "address" to page.address,
        "name" to page.name,
        "serverId" to page.serverId,
        "userId" to page.userId,
        "deviceId" to page.deviceId,
    )
    page.token?.let { userInfo["token"] = it }
    NSNotificationCenter.defaultCenter.postNotificationName(openServerWebPageNotification, null, userInfo)
    return true
}
