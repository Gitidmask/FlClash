package core

import (
	"context"
	"fmt"
	"net/netip"
	"strings"
	"time"

	"github.com/metacubex/mihomo/adapter/outbound"
)

const (
	tailscaleOperationTimeout = 40 * time.Second
	tailscalePingTimeout      = 5 * time.Second
)

func resolveTailscale(name string) (*outbound.Tailscale, error) {
	proxy := lookupProxy(name)
	if proxy == nil {
		return nil, &MethodError{
			Code:    "not_found",
			Message: fmt.Sprintf("proxy %q was not found", name),
		}
	}
	tailscale, ok := adapterAs[*outbound.Tailscale](proxy)
	if !ok {
		return nil, &MethodError{
			Code:    "invalid_proxy",
			Message: fmt.Sprintf("proxy %q is not Tailscale", name),
		}
	}
	return tailscale, nil
}

func handleTailscaleStatus(params NameParams) (TailscaleStatusResult, error) {
	tailscale, err := resolveTailscale(params.Name)
	if err != nil {
		return TailscaleStatusResult{}, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), tailscaleOperationTimeout)
	defer cancel()
	status, err := tailscale.Status(ctx)
	if err != nil {
		return TailscaleStatusResult{}, err
	}
	peers := make([]TailscalePeer, 0, len(status.Peers))
	for _, peer := range status.Peers {
		peers = append(peers, TailscalePeer{
			Hostname:  peer.Hostname,
			OS:        peer.OS,
			Online:    peer.Online,
			Active:    peer.Active,
			Direct:    peer.Direct,
			PeerRelay: peer.PeerRelay,
			Relay:     peer.Relay,
			RelayName: peer.RelayName,
			Addresses: peer.Addresses,
		})
	}
	return TailscaleStatusResult{
		BackendState:   status.BackendState,
		AuthURL:        status.AuthURL,
		Hostname:       status.Hostname,
		ControlURL:     status.ControlURL,
		InterfaceName:  status.InterfaceName,
		MagicDNSSuffix: status.MagicDNSSuffix,
		Addresses:      status.Addresses,
		Health:         status.Health,
		Online:         status.Online,
		Routes:         status.Routes,
		Peers:          peers,
	}, nil
}

func handleTailscalePing(params TailscalePingParams) (TailscalePingResult, error) {
	address, err := netip.ParseAddr(strings.TrimSpace(params.Address))
	if err != nil {
		return TailscalePingResult{}, &MethodError{
			Code:    "invalid_arguments",
			Message: fmt.Sprintf("invalid Tailscale address %q", params.Address),
		}
	}
	tailscale, err := resolveTailscale(params.Name)
	if err != nil {
		return TailscalePingResult{}, err
	}
	ctx, cancel := context.WithTimeout(
		context.Background(),
		tailscalePingTimeout,
	)
	defer cancel()
	result, err := tailscale.Ping(ctx, address)
	if err != nil {
		return TailscalePingResult{}, err
	}
	if result == nil {
		return TailscalePingResult{}, fmt.Errorf(
			"tailscale ping %s returned no result",
			address,
		)
	}
	return TailscalePingResult{
		LatencyMS: result.LatencyMS,
		Direct:    result.Direct,
		PeerRelay: result.PeerRelay,
		Relay:     result.Relay,
		RelayName: result.RelayName,
	}, nil
}

func handleTailscaleLogin(params NameParams) error {
	tailscale, err := resolveTailscale(params.Name)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), tailscaleOperationTimeout)
	defer cancel()
	return tailscale.Login(ctx)
}

func handleTailscaleLogout(params NameParams) error {
	tailscale, err := resolveTailscale(params.Name)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), tailscaleOperationTimeout)
	defer cancel()
	return tailscale.Logout(ctx)
}
