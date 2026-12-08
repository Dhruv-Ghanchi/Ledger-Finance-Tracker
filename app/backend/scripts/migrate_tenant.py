import sys


if __name__ == "__main__":
    print(
        "This legacy tenant migration is no longer supported. "
        "Use scripts/atlas_to_postgres.py --default-user-id <firebase_uid> "
        "to review ownerless Atlas records, then follow its backup and "
        "source-quiescence requirements before applying the import.",
        file=sys.stderr,
    )
    raise SystemExit(2)
