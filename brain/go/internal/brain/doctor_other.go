//go:build !linux

package brain

// linuxToolReport is empty off Linux: there are no Linux tools to
// report, and doctor must not claim any.
func linuxToolReport() (executorTool, screenTool, hint string) {
	return "", "", ""
}
