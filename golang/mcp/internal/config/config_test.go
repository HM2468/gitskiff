package config

import (
	"os"
	"strings"
	"testing"
)

func TestExampleConfigParses(t *testing.T) {
	c, err := Load("../../config/mcp.yml.example")
	if err != nil {
		t.Fatal(err)
	}
	if c.App.PublicURL != "https://gitskiff.example.com/mcp" || !c.CacheEnabled() || c.RedisConfig().PoolSize != 10 {
		t.Errorf("unexpected config %+v", c)
	}
}

func TestDevTemplateParsesOnceRendered(t *testing.T) {
	raw, err := os.ReadFile("../../config/mcp.dev.yml.tmpl")
	if err != nil {
		t.Fatal(err)
	}
	rendered := os.Expand(string(raw), func(name string) string {
		return map[string]string{
			"GITSKIFF_HOST": "gitskiff.test", "GITSKIFF_PROTOCOL": "https", "GITSKIFF_RAILS_URL": "http://localhost:3000", "GITSKIFF_INTERNAL_TOKEN": "secret",
		}[name]
	})
	c, err := Parse([]byte(rendered))
	if err != nil {
		t.Fatal(err)
	}
	if c.App.PublicURL != "https://gitskiff.test/mcp" || c.CacheEnabled() {
		t.Errorf("unexpected config %+v", c)
	}
}

func TestDefaultsAndValidation(t *testing.T) {
	c, err := Parse([]byte(`
app:
  public_url: "https://g.example/mcp/"
  authorization_server: "https://g.example"
  rails_url: "http://rails:3000"
  internal_token: "s"
`))
	if err != nil {
		t.Fatal(err)
	}
	if c.App.PublicURL != "https://g.example/mcp" || c.App.Address != "0.0.0.0:3005" || c.Introspection.CacheTTL != 60 {
		t.Errorf("defaults not applied: %+v", c)
	}

	_, err = Parse([]byte("app:\n  public_url: \"/mcp\"\n"))
	for _, want := range []string{"app.public_url", "app.rails_url", "app.internal_token"} {
		if err == nil || !strings.Contains(err.Error(), want) {
			t.Errorf("error %v should mention %s", err, want)
		}
	}

	if _, err := Parse([]byte("app:\n  pubilc_url: x\n")); err == nil {
		t.Error("unknown keys must be rejected")
	}
}
