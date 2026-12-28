/// „1 Termin“, „3 Termine“: Zahl mit passender Einzahl oder Mehrzahl.
func counted(_ count: Int, _ singular: String, _ plural: String) -> String {
    "\(count) \(count == 1 ? singular : plural)"
}
