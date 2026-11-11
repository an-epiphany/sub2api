package server

import (
	"github.com/Wei-Shaw/sub2api/internal/pkg/telemetry"
	"github.com/gin-gonic/gin"
)

// telemetryMiddleware wraps telemetry.Middleware in package server so router.go
// stays free of custom imports that would conflict with upstream syncs.
func telemetryMiddleware() gin.HandlerFunc {
	return telemetry.Middleware(telemetryRequestAttributes)
}
