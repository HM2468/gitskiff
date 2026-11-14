package main

import (
	"reflect"
	"testing"

	"gitgate/internal/proxy"
)

func TestGitConfigOptions(t *testing.T) {
	pushWant := func(denyNonFastForwards string) []string {
		want := append([]string{}, proxy.HiddenRefsPull...)
		want = append(want, proxy.HiddenRefsPush...)
		return append(want, "receive.denyNonFastForwards="+denyNonFastForwards)
	}

	for _, tp := range []struct {
		desc string
		ctx  TransportContext
		want []string
	}{
		{
			desc: "pull request has no receive-pack options",
			ctx:  TransportContext{},
			want: proxy.HiddenRefsPull,
		},
		{
			desc: "push always sends the non-fast-forwards flag",
			ctx:  TransportContext{IsPush: true, DenyNonFastForwards: false},
			want: pushWant("false"),
		},
		{
			desc: "push with the guard enabled",
			ctx:  TransportContext{IsPush: true, DenyNonFastForwards: true},
			want: pushWant("true"),
		},
	} {
		t.Run(tp.desc, func(t *testing.T) {
			got := tp.ctx.gitConfigOptions()
			if !reflect.DeepEqual(got, tp.want) {
				t.Errorf("gitConfigOptions() = %v, want %v", got, tp.want)
			}
		})
	}
}
