//go:build !with_gvisor

package box

// startGVisorPumps is a no-op when the c-archive is built without with_gvisor.
func (t *NEPacketTun) startGVisorPumps() {}

func (t *NEPacketTun) closeGVisorEndpoint() {}
