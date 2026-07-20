package main

import "C"
import Sserver "segment/server"

//export GRPCSERVER
func GRPCSERVER(authToken *C.char) C.int {
	if authToken == nil {
		return 0
	}
	return C.int(Sserver.StartGRPCServer(C.GoString(authToken)))
}

//export ENFORCE_BINDING
func ENFORCE_BINDING() {}

func main() {}
