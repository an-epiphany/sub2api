package repository

import (
	"net/http"

	"github.com/Wei-Shaw/sub2api/internal/pkg/telemetry"
)

// instrumentUpstreamClient wraps telemetry.InstrumentUpstreamClient in package
// repository so http_upstream.go stays free of custom imports that would
// conflict with upstream syncs.
func instrumentUpstreamClient(client *http.Client, accountID int64) *http.Client {
	return telemetry.InstrumentUpstreamClient(client, accountID)
}
