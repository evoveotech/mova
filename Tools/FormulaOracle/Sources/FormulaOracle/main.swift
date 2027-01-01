import StrandAnalytics

// spec-041 parity oracle — see Package.swift for the contract. Output shape:
// `owed.<applied>.v<current>=<verdict>` for every stamp in the sweep, then the two
// shared literals so the Kotlin test pins them from the same run.

func owe(_ applied: Int?) -> String {
    FormulaRescorePolicy.isRescoreOwed(appliedVersion: applied) ? "true" : "false"
}

let stamps: [(String, Int?)] = [
    ("absent", nil), ("neg1", -1), ("zero", 0), ("one", 1), ("two", 2), ("intMax", Int.max),
]
print("current=\(FormulaRescorePolicy.currentFormulaVersion)")
print("key=\(FormulaRescorePolicy.appliedVersionKey)")
for (label, stamp) in stamps {
    print("owed.\(label)=\(owe(stamp))")
}
