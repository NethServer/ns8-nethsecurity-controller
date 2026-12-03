package methods

import (
	"os"
	"path/filepath"
	"testing"
)

func TestWriteCRLBundle(t *testing.T) {
	dir := t.TempDir()
	crl := filepath.Join(dir, "crl.pem")
	legacy := filepath.Join(dir, "legacy.pem")
	bundle := filepath.Join(dir, "bundle.pem")
	os.WriteFile(crl, []byte("new\n"), 0644)
	os.WriteFile(legacy, []byte("old\n"), 0644)

	if err := writeCRLBundle(crl, legacy, bundle); err != nil {
		t.Fatal(err)
	}
	got, _ := os.ReadFile(bundle)
	if string(got) != "new\nold\n" {
		t.Fatalf("bundle = %q", got)
	}

	// a missing list leaves the old bundle in place
	if err := writeCRLBundle(crl, filepath.Join(dir, "missing.pem"), bundle); err == nil {
		t.Fatal("expected an error for a missing list")
	}
	got, _ = os.ReadFile(bundle)
	if string(got) != "new\nold\n" {
		t.Fatalf("bundle changed to %q", got)
	}
}
