"""tools/add_ability_list.py reads the Wowhead paste formats the maintainer sends."""
import os, sys, unittest
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
import add_ability_list as al

class Parse(unittest.TestCase):
    def test_plain_table_with_trailing_tabs(self):
        rows = al.parse("New\t\t\nEntangling Roots\nPhysical\nUnchanged\t\t\nSummon Player\nPhysical\nNew\t\t\nHeaven's Wrath\nNature\n")
        self.assertEqual([(r["name"], r["school"], r["change"]) for r in rows],
                         [("Entangling Roots", "Physical", "New"), ("Summon Player", "Physical", "Unchanged"), ("Heaven's Wrath", "Nature", "New")])

    def test_mode_column_shares_the_school_line(self):
        rows = al.parse("New\t\t\nBerserk\nAll\tPhysical\nNew\t\t\nMulti-Shot\nAll\tNature\nNew\nFreezing Arrow\n10-player\tFrost\n")
        self.assertEqual([(r["name"], r["school"]) for r in rows], [("Berserk", "Physical"), ("Multi-Shot", "Nature"), ("Freezing Arrow", "Frost")])

    def test_updated_rows_keep_what_changed_and_the_rank(self):
        rows = al.parse("Updated\nValues changed\nMoonfire\nRank 2\nArcane\nUpdated\nRenamed\nFrost Trap\nFrost\n")
        self.assertEqual(rows[0], {"name": "Moonfire", "school": "Arcane", "change": "Updated (Values changed; Rank 2)"})
        self.assertEqual(rows[1], {"name": "Frost Trap", "school": "Frost", "change": "Updated (Renamed)"})

    def test_boss_page_gives_the_names_only(self):
        rows = al.parse_page("Rotting Spit\nA 3-second cast that launches 3 purple projectiles that land near players.\nBoiling Scream\nA 2-second cast by the boss that deals damage.\nUnstable Possession\nA buff on the boss increasing its damage dealt by 5%.")
        self.assertEqual([r["name"] for r in rows], ["Rotting Spit", "Boiling Scream", "Unstable Possession"])

    def test_page_with_icons_repeats_each_name(self):
        rows = al.parse_page("Ancient of Decay Abilities\nMycosis Icon Mycosis\nInfected by parasitic spores. Suffering Nature damage every sec.\nPutrid Strike Icon Putrid Strike\nComing soon.")
        self.assertEqual([r["name"] for r in rows], ["Mycosis", "Putrid Strike"])
        rows = al.parse_page("Prismatic Aegis Icon Prismatic Aegis\nA barrage of missiles.\nFel Kindling\nVaelorian engulfs enemies in flame.\nImmolation Aura Icon Immolation Aura\nVaelorian engulfs enemies in flame.")
        self.assertEqual([r["name"] for r in rows], ["Prismatic Aegis", "Fel Kindling", "Immolation Aura"], "a name without an icon line is kept, in order")

    def test_a_row_without_a_school_is_refused(self):
        with self.assertRaises(SystemExit):
            al.parse("New\nBerserk\nNew\nEnrage\nPhysical\n")

if __name__ == "__main__":
    unittest.main()
