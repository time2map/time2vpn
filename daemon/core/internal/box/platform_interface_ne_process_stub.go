//go:build !darwin

package box

import (
	"os"

	"github.com/sagernet/sing-box/adapter"
)

func (p *NEPlatformInterface) UsePlatformConnectionOwnerFinder() bool {
	return false
}

func (p *NEPlatformInterface) FindConnectionOwner(request *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, error) {
	_ = request
	return nil, os.ErrInvalid
}
