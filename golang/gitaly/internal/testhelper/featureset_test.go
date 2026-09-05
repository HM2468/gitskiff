package testhelper

import (
	"context"
	"testing"

	"github.com/stretchr/testify/require"
	ff "gitskiff.dev/gitaly/v15/internal/featureflag"
	"google.golang.org/grpc/metadata"
)

var (
	featureFlagA = ff.FeatureFlag{Name: "test_feature_flag_a"}
	featureFlagB = ff.FeatureFlag{Name: "test_feature_flag_b"}
)

func TestNewFeatureSets(t *testing.T) {
	testcases := []struct {
		desc     string
		features []ff.FeatureFlag
		expected FeatureSets
	}{
		{
			desc:     "single feature flag",
			features: []ff.FeatureFlag{featureFlagA},
			expected: FeatureSets{
				FeatureSet{
					features: map[ff.FeatureFlag]bool{featureFlagA: false},
				},
				FeatureSet{
					features: map[ff.FeatureFlag]bool{featureFlagA: true},
				},
			},
		},
		{
			desc:     "two feature flags",
			features: []ff.FeatureFlag{featureFlagA, featureFlagB},
			expected: FeatureSets{
				FeatureSet{
					features: map[ff.FeatureFlag]bool{
						featureFlagA: false,
						featureFlagB: false,
					},
				},
				FeatureSet{
					features: map[ff.FeatureFlag]bool{
						featureFlagA: true,
						featureFlagB: false,
					},
				},
				FeatureSet{
					features: map[ff.FeatureFlag]bool{
						featureFlagA: false,
						featureFlagB: true,
					},
				},
				FeatureSet{
					features: map[ff.FeatureFlag]bool{
						featureFlagA: true,
						featureFlagB: true,
					},
				},
			},
		},
	}

	for _, tc := range testcases {
		t.Run(tc.desc, func(t *testing.T) {
			featureSets := NewFeatureSets(tc.features...)
			require.Equal(t, tc.expected, featureSets)
		})
	}
}

func TestFeatureSets_Run(t *testing.T) {
	// This test depends on feature flags being default-enabled in the test
	// context, which requires those flags to exist in the ff.All slice. So
	// let's just append them here so we do not need to use a "real"
	// feature flag, as that would require constant change when we remove
	// old feature flags.
	defer func(old []ff.FeatureFlag) {
		ff.All = old
	}(ff.All)
	ff.All = append(ff.All, featureFlagA, featureFlagB)

	var featureFlags [][2]bool
	NewFeatureSets(featureFlagB, featureFlagA).Run(t, func(t *testing.T, ctx context.Context) {
		incomingMD, ok := metadata.FromIncomingContext(ctx)
		require.True(t, ok)

		outgoingMD, ok := metadata.FromOutgoingContext(ctx)
		require.True(t, ok)

		require.Equal(t, incomingMD, outgoingMD)

		featureFlags = append(featureFlags, [2]bool{
			featureFlagA.IsEnabled(ctx), featureFlagB.IsEnabled(ctx),
		})
	})

	require.Equal(t, [][2]bool{
		{false, false},
		{false, true},
		{true, false},
		{true, true},
	}, featureFlags)
}
