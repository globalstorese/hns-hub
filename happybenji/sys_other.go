//go:build !windows

package main

func activePowerPlan() string                                  { return "" }
func setHighPerformance() bool                                 { return false }
func setPowerPlan(string) error                                { return nil }
func gameRunning() bool                                        { return false }
func setFullscreenOptimizationsOff(exe string, off bool) error { return nil }
