package featureflag

// GPGSigning enables the use of Git v2.41.
var GPGSigning = NewFeatureFlag(
	"gpg_signing",
	true,
)
