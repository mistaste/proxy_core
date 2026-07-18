//go:build windows

package main

import "C"
import "segment/libtun"

//export StartVPNWindows
func StartVPNWindows(adapterName *C.char, proxyAddress *C.char, serverIP *C.char, mtu C.int) C.int {
	err := libtun.StartWintun(
		C.GoString(adapterName),
		C.GoString(proxyAddress),
		C.GoString(serverIP),
		int(mtu),
		nil,
	)
	if err != nil {
		return 1
	}
	return 0
}

//export StopVPNWindows
func StopVPNWindows() C.int {
	libtun.Stop()
	return 0
}

//export IsVPNRunning
func IsVPNRunning() C.int {
	if libtun.IsStarted() {
		return 1
	}
	return 0
}
