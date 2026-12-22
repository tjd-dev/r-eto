#!/usr/bin/env swift
// Run with swift MinisTests/Standalone/EtoRecipeScaleTests.swift from src/ios.
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let source = try String(contentsOf: root.appendingPathComponent("Fork/Stationery/EtoRecipeScale.swift"), encoding: .utf8)
let test = source + ##"""

var failures = 0
func check(_ text: String, _ factor: Double, _ expected: String) {
    let got = EtoRecipeScale.scale(text, by: factor)
    if got != expected { failures += 1; print("FAIL \(text) x\(factor): \(got), expected \(expected)") }
}
check("115 g butter", 2, "230 g butter")
check("115g butter", 0.2, "23g butter")
check("1 1/2 cups flour", 2, "3 cups flour")
check("1½ cups flour", 0.5, "¾ cups flour")
check("½ tsp salt", 3, "1½ tsp salt")
check("1/3 cup oil", 2, "⅔ cup oil")
check("2-3 cloves garlic", 2, "4-6 cloves garlic")
check("2 – 3 cloves garlic", 2, "4 – 6 cloves garlic")
check("1,000 g flour", 2, "2000 g flour")
check("1,5 kg potatoes", 2, "3 kg potatoes")
check("2 large eggs", 1.6, "3 large eggs")
check("3 bananas", 1.1, "3½ bananas")
check("1 tsp baking soda", 1.6, "1⅝ tsp baking soda")
check("1 tsp vanilla", 0.05, "0.05 tsp vanilla")
check("2 eggs", 0.5, "1 eggs")
check("1 cup (240 ml) milk", 2, "2 cup (480 ml) milk")
check("1 (400 g) can tomatoes", 2, "2 (400 g) can tomatoes")
check("2 cans (400 g each) tomatoes", 2, "4 cans (400 g each) tomatoes")
for text in ["Salt to taste", "5-spice powder", "70% dark chocolate", "00 flour", "1-inch piece of ginger", "1/2-inch slice", ""] {
    check(text, 2, text)
}
check("115.0 g butter", 1, "115.0 g butter")
precondition(EtoRecipeScale.range(for: 1) == 1...12 && EtoRecipeScale.range(for: 10) == 1...40 && EtoRecipeScale.range(for: 100) == 1...100)
for text in ["115 g butter", "1 cup (240 ml) milk", "2 eggs", "⅓ cup oil"] {
    let widest = EtoRecipeScale.widest(text, servings: 10).count
    for n in EtoRecipeScale.range(for: 10) where EtoRecipeScale.scale(text, by: Double(n) / 10).count > widest {
        failures += 1; print("FAIL \(text) at \(n) is wider than reserved")
    }
}
if failures > 0 { exit(1) }
print("PASS amounts, ranges, fractions, package sizes and reserved widths")
"""##

let url = FileManager.default.temporaryDirectory.appendingPathComponent("eto-scale-\(UUID().uuidString).swift")
try test.write(to: url, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: url) }
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
process.arguments = [url.path]
try process.run()
process.waitUntilExit()
exit(process.terminationStatus)
