// Command balancer is an HTTP load balancer. See docs/design.md.
package main

import (
	"fmt"
	"os"
)

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, "balancer:", err)
		os.Exit(1)
	}
}

// run is the real entry point. It returns an error instead of exiting, so that
// deferred cleanup always runs and the startup logic can be tested.
// It does nothing yet; milestone M1 starts the proxy and admin servers here.
func run() error {
	return nil
}
