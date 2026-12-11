"""People step: merge the three people sources into one row per person, then test it.

Builds schema `people` from staging:
- people.person_source_map  (source, record_id, person_id): every source record -> its person
- people.person             one golden record per person (sql/people/10_person.sql)
- people.source_record      every source record in one shape, with its person_id
- people.match_links        every link used to merge records, and the rule behind it
- people.match_skipped      rule-3 candidates that were not merged, and why

Matching rules, in order:
1. email              same normalised email (all vendor emails, CRM email)
2. linkedin           same LinkedIn slug (vendor, scraped)
3. name_company_city  CRM <-> scraped only: same name (accents and case ignored),
                      company (case ignored) and canonical city, all non-null
Never name alone, title or phone: names repeat across different people, and phone
numbers are shared test numbers (#39).

Rules 1 and 2 are SQL in sql/people/. Rule 3 runs in Python because comparing
names without accents is simpler and more reliable with unicodedata than in SQL.
Records connected directly or through a chain of links are one person
(union-find).
"""
import os
import unicodedata
from collections import Counter, defaultdict

import psycopg
from psycopg.rows import dict_row

from pipeline.load_raw import DEFAULT_DATABASE_URL

SOURCE_RECORD_COLUMNS = [
    "person_id", "source", "record_id", "full_name", "name_key", "email",
    "personal_email", "phone", "linkedin_slug", "title", "company", "city", "updated_at",
]

# The name test must show every offending person, not just the first few:
# each one is a wrong merge to investigate.
SHOW_ALL_ROWS = {"test_one_name_per_person"}


def run(project_root):
    """Rebuild schema people, run the tests, and print the merge counts."""
    url = os.environ.get("DATABASE_URL", DEFAULT_DATABASE_URL)
    sql_dir = project_root / "sql" / "people"
    test_files = sorted((project_root / "sql" / "tests" / "people").glob("*.sql"))

    with psycopg.connect(url, autocommit=True) as conn:
        # One transaction for the drop, every table and every test: if any of them
        # fails, Postgres rolls it all back and the previous people schema stays.
        with conn.transaction(), conn.cursor(row_factory=dict_row) as cur:
            # Same as staging: every timestamp is read and compared in UTC.
            cur.execute("SET LOCAL TIME ZONE 'UTC'")

            # Rebuild from nothing so running the build twice gives the same result.
            cur.execute("DROP SCHEMA IF EXISTS people CASCADE")
            cur.execute("CREATE SCHEMA people")
            cur.execute(read_sql(sql_dir / "00_create_tables.sql"))

            # Every source record, in a fixed order so everything below is deterministic.
            records = cur.execute(read_sql(sql_dir / "01_source_records.sql")).fetchall()
            for r in records:
                r["node"] = (r["source"], r["record_id"])
                r["name_key"] = name_key(r["full_name"])
            records.sort(key=lambda r: r["node"])

            # Each record starts as its own group; it carries its LinkedIn slug so
            # rule 3 can see which slugs a group already holds.
            groups = UnionFind({r["node"]: r["linkedin_slug"] for r in records})

            # Rules 1 and 2: every link is applied, in a fixed order.
            email_links = fetch_links(cur, sql_dir / "02_links_email.sql", "email")
            linkedin_links = fetch_links(cur, sql_dir / "03_links_linkedin.sql", "linkedin")
            for a, b, _rule, _value in email_links + linkedin_links:
                groups.union(a, b)

            # Rule 3: only where it is unambiguous and doesn't mix two LinkedIn profiles.
            rule3_links, skipped = apply_rule3(groups, records)

            person_of = assign_person_ids(groups, records)

            write_rows(cur, "people.source_record", SOURCE_RECORD_COLUMNS,
                       [[person_of[r["node"]]] + [r[c] for c in SOURCE_RECORD_COLUMNS[1:]]
                        for r in records])
            write_rows(cur, "people.person_source_map", ["source", "record_id", "person_id"],
                       [[r["source"], r["record_id"], person_of[r["node"]]] for r in records])
            write_rows(cur, "people.match_links",
                       ["source_a", "record_a", "source_b", "record_b", "rule", "match_value"],
                       [[*a, *b, rule, value]
                        for a, b, rule, value in email_links + linkedin_links + rule3_links])
            write_rows(cur, "people.match_skipped",
                       ["source_a", "record_a", "source_b", "record_b", "match_key", "reason"],
                       [[*a, *b, key, reason] for a, b, key, reason in skipped])

            # The golden record is SQL so each field's rule can be read in one place.
            cur.execute(read_sql(sql_dir / "10_person.sql"))

            # Tests run inside the same transaction on purpose: a failed test rolls
            # back the whole people build instead of leaving a wrong merge behind.
            for path in test_files:
                run_test(cur, path)

            by_n_sources = cur.execute(
                "SELECT cardinality(sources) AS n_sources, count(*) AS n "
                "FROM people.person GROUP BY 1 ORDER BY 1"
            ).fetchall()

    # Printed only after the transaction committed, i.e. once every test passed.
    print_summary(records, email_links, linkedin_links, rule3_links, skipped,
                  len(set(person_of.values())), by_n_sources, len(test_files))


class UnionFind:
    """Groups records connected directly or through a chain of links.

    Each group is identified by its root, which is always its smallest
    (source, record_id): that makes roots independent of the order of unions.
    The set of LinkedIn slugs in each group is kept up to date on every union.
    """

    def __init__(self, slug_by_node):
        self.parent = {node: node for node in slug_by_node}
        self.slugs = {node: {slug} if slug else set() for node, slug in slug_by_node.items()}

    def find(self, node):
        # Path halving: point nodes closer to the root as we walk up, so later
        # finds are fast. It doesn't change which root a node belongs to.
        while self.parent[node] != node:
            self.parent[node] = self.parent[self.parent[node]]
            node = self.parent[node]
        return node

    def union(self, a, b):
        root_a, root_b = self.find(a), self.find(b)
        if root_a == root_b:
            return
        root, child = min(root_a, root_b), max(root_a, root_b)
        self.parent[child] = root
        self.slugs[root] |= self.slugs.pop(child)

    def slugs_of(self, node):
        return self.slugs[self.find(node)]


def name_key(name):
    """Name for comparison: accents removed, case folded, spaces collapsed.

    NFKD splits 'ë' into 'e' plus a combining mark, which is then dropped, so
    'Zoë' == 'Zoe' and 'José' == 'Jose'. casefold() is a stronger lower() that
    also handles letters like 'ß'.
    """
    if not name:
        return None
    decomposed = unicodedata.normalize("NFKD", name)
    without_accents = "".join(ch for ch in decomposed if not unicodedata.combining(ch))
    return " ".join(without_accents.casefold().split()) or None


def company_key(company):
    """Company for comparison: case ignored, spaces collapsed."""
    return " ".join(company.casefold().split())


def fetch_links(cur, path, rule):
    """Run a link query and return [(node_a, node_b, rule, match_value)], sorted.

    The SQL already returns each pair once; ordering the pair here in Python makes
    node_a always the smaller record, whatever the database's text collation.
    """
    links = []
    for row in cur.execute(read_sql(path)):
        a = (row["source_a"], row["record_a"])
        b = (row["source_b"], row["record_b"])
        links.append((min(a, b), max(a, b), rule, row["match_value"]))
    return sorted(links)


def apply_rule3(groups, records):
    """Rule 3: link a CRM contact and a scraped profile with the same name, company and city.

    Name + company + city is weaker evidence than an email or a LinkedIn slug, so it is
    only used when it points to one person on each side:
    - ambiguous: the key's CRM records, or its scraped records, belong to more than
      one group after rules 1 and 2. Two CRM duplicates of one person that were
      already merged by email count as one, but two separate people with the same
      name at the same company in the same city can't be told apart.
    - linkedin_conflict: the merge would put two different LinkedIn slugs in one person.

    Returns (links, skipped). Every CRM x scraped pair under a key is logged as a
    link or as skipped, so each decision can be traced back.
    """
    # Candidates grouped by key. Only CRM and scraped records with all three fields.
    by_key = defaultdict(lambda: {"crm": [], "scraped": []})
    for r in records:
        if r["source"] in ("crm", "scraped") and r["name_key"] and r["company"] and r["city"]:
            key = (r["name_key"], company_key(r["company"]), r["city"])
            by_key[key][r["source"]].append(r["node"])

    # Ambiguity is judged on the groups as they stand after rules 1 and 2, before any
    # rule-3 merge, so the answer doesn't depend on the order keys are processed in.
    group_after_rules_1_2 = {
        node: groups.find(node)
        for sides in by_key.values() for nodes in sides.values() for node in nodes
    }

    links, skipped = [], []
    for key in sorted(by_key):
        crm, scraped = sorted(by_key[key]["crm"]), sorted(by_key[key]["scraped"])
        if not crm or not scraped:
            continue  # nothing to match on the other side
        key_text = " | ".join(key)
        pairs = [(c, s) for c in crm for s in scraped]

        crm_groups = {group_after_rules_1_2[c] for c in crm}
        scraped_groups = {group_after_rules_1_2[s] for s in scraped}
        if len(crm_groups) != 1 or len(scraped_groups) != 1:
            skipped += [(c, s, key_text, "ambiguous") for c, s in pairs]
            continue

        # Checked against the current groups, which include earlier rule-3 merges,
        # so two rule-3 merges can't together put two slugs in one person.
        if len(groups.slugs_of(crm[0]) | groups.slugs_of(scraped[0])) > 1:
            skipped += [(c, s, key_text, "linkedin_conflict") for c, s in pairs]
            continue

        groups.union(crm[0], scraped[0])
        links += [(c, s, "name_company_city", key_text) for c, s in pairs]

    return links, skipped


def assign_person_ids(groups, records):
    """Map every record to a person_id: 'p_' + a 5-digit number.

    People are numbered in the order of their smallest (source, record_id), so the
    same merge always gives the same IDs. 5 digits fit the 4,966 records, the most
    people there can be.
    """
    members = defaultdict(list)
    for r in records:
        members[groups.find(r["node"])].append(r["node"])

    person_of = {}
    for number, group in enumerate(sorted(members.values(), key=min), start=1):
        for node in group:
            person_of[node] = f"p_{number:05d}"
    return person_of


def write_rows(cur, table, columns, rows):
    """Bulk-load rows with COPY (one command instead of one INSERT per row)."""
    with cur.copy(f"COPY {table} ({', '.join(columns)}) FROM STDIN") as copy:
        for row in rows:
            copy.write_row(row)


def run_test(cur, path):
    """Run one test query. Rows returned are rule violations, so any row fails the build."""
    bad_rows = cur.execute(read_sql(path)).fetchall()
    if bad_rows:
        shown_rows = bad_rows if path.stem in SHOW_ALL_ROWS else bad_rows[:5]
        shown = "\n".join(f"    {row}" for row in shown_rows)
        raise RuntimeError(
            f"people test {path.stem} failed: {len(bad_rows)} bad row(s). "
            f"Showing {len(shown_rows)}:\n{shown}"
        )


def read_sql(path):
    return path.read_text(encoding="utf-8")


def print_summary(records, email_links, linkedin_links, rule3_links, skipped,
                  n_people, by_n_sources, n_tests):
    print("  records per source:")
    for source, n in sorted(Counter(r["source"] for r in records).items()):
        print(f"    {source:<10} {n:>7,}")
    print(f"    {'total':<10} {len(records):>7,}")

    print("  links per rule:")
    for rule, links in [("email", email_links), ("linkedin", linkedin_links),
                        ("name_company_city", rule3_links)]:
        print(f"    {rule:<18} {len(links):>7,}")

    print("  rule-3 candidate pairs skipped:")
    reasons = Counter(reason for *_, reason in skipped)
    for reason in ("ambiguous", "linkedin_conflict"):
        print(f"    {reason:<18} {reasons.get(reason, 0):>7,}")

    print(f"  unique people: {n_people:,}")
    print("  people by number of sources:")
    for row in by_n_sources:
        print(f"    {row['n_sources']} source(s) {row['n']:>7,}")
    print(f"  {n_tests} people tests passed")
