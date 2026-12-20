#!/bin/sh
# This script is used to update the data needed to read and create WynnBuilder links.
#
# Links only contain numeric ids, which can be different in every version of WynnBuilder. The position of a version in
# the output is the version number used in links. The last version is complete, all others only contain what has to be
# changed in the version after it, where null means that the entry does not exist.

TARGET_DIR=$(cd $(dirname "$0")/.. >/dev/null 2>&1 && pwd)/Reference

cd $TARGET_DIR

REPO_DIR=wynnbuilder_repo.tmp
VERSIONS_DIR=wynnbuilder_versions.tmp
rm -rf $REPO_DIR $VERSIONS_DIR

abort() {
    rm -rf $REPO_DIR $VERSIONS_DIR wynnbuilder.json.tmp
    echo "Error: $1, aborting"
    exit 1
}

# The data is split into several files for every version, so only download the needed directories with git
git clone --quiet --depth 1 --filter=blob:none --sparse "https://github.com/wynnbuilder/wynnbuilder.github.io.git" $REPO_DIR \
    && git -C $REPO_DIR sparse-checkout set data js \
    || abort "Could not download the WynnBuilder repository"

# The list of versions is only available as an array in a JavaScript file
VERSIONS=$(sed -n '/wynn_version_names *= *\[/,/\]/p' $REPO_DIR/js/load_item.js | grep -oE '[0-9]+(\.[0-9]+)+')

if [ -z "$VERSIONS" ]; then
    abort "Could not find the list of WynnBuilder versions"
fi

# Only keep the data that is not available in the other files of this repository
mkdir $VERSIONS_DIR
INDEX=100
for VERSION in $VERSIONS; do
    DATA_DIR=$REPO_DIR/data/$VERSION

    # The index keeps the files in the correct order
    INDEX=$((INDEX + 1))
    jq -n \
        --arg version "$VERSION" \
        --slurpfile constants $DATA_DIR/encoding_consts.json \
        --slurpfile items $DATA_DIR/items.json \
        --slurpfile tomes $DATA_DIR/tomes.json \
        --slurpfile ingredients $DATA_DIR/ingreds.json \
        --slurpfile recipes $DATA_DIR/recipes.json \
        --slurpfile aspects $DATA_DIR/aspects.json \
        --slurpfile abilities $DATA_DIR/atree.json '
        def by_id(value): map({ key: (.id | tostring), value: value }) | from_entries;
        def game_name:
            (.displayName // .name | gsub("֎"; "")) as $name
            | if .tier == "Mythic" then $name | sub("^Masterwork "; "Ascended ") else $name end;
        # WynnBuilder spells some abilities differently than the game does
        def ability_name:
            {
                "Nightcloak Knife": "Nightcloak Knives",
                "Sniffer Dog": "Sniffer Dogs",
                "Tenmpestuous Winds": "Tempestuous Winds",
                "Transcience": "Transience"
            }[.display_name] // .display_name;
        def names: map(select(has("remapID") | not)) | by_id(game_name);
        def replacements: map(select(has("remapID"))) | by_id(.remapID);
        # The "Any" class only exists in some versions, and is always empty
        def by_class(value): del(.Any) | with_entries({ key: (.key | ascii_downcase), value: (.value | value) });

        {
            version: $version,
            constants: ($constants[0] | {
                itemIdBits: .ITEM_ID_BITLEN,
                tomeSlots: .TOME_NUM,
                tomeIdBits: .TOME_ID_BITLEN,
                skillPointBits: .MAX_SP_BITLEN,
                levelBits: .LEVEL_BITLEN,
                maxLevel: .MAX_LEVEL,
                aspectSlots: .NUM_ASPECTS,
                aspectIdBits: .ASPECT_ID_BITLEN,
                aspectTierBits: .ASPECT_TIER_BITLEN,
                powderTiers: .POWDER_TIERS,
                powderIdBits: .POWDER_ID_BITLEN,
                powderWrapBits: .POWDER_WRAPPER_BITLEN
            }),
            items: ($items[0].items | names),
            replacedItems: ($items[0].items | replacements),
            tomes: ($tomes[0].tomes | names),
            replacedTomes: ($tomes[0].tomes | replacements),
            ingredients: ($ingredients[0] | by_id(.name)),
            recipes: ($recipes[0].recipes | by_id(.name)),
            aspects: ($aspects[0] | by_class(by_id(.displayName))),
            abilities: ($abilities[0] | by_class(by_id({ name: ability_name, parents: .parents })))
        }

        # A missing constant would make links unreadable, so do not silently store it as null
        | if any(.constants[]; . == null) then error("Missing constant in version " + $version) else . end
    ' > $VERSIONS_DIR/$INDEX.json || abort "Could not read the data of WynnBuilder version $VERSION"
done

jq -b -c -s --sort-keys '
    # Returns what has to be changed in $from to get $to
    def changes($from; $to):
        reduce (($from + $to) | keys_unsorted[]) as $key ({};
            if $from[$key] == $to[$key] then
                .
            elif ($from[$key] | type) == "object" and ($to[$key] | type) == "object" then
                .[$key] = changes($from[$key]; $to[$key])
            else
                .[$key] = $to[$key]
            end
        );

    . as $versions
    | [range(length) | if . == ($versions | length) - 1 then $versions[.] else changes($versions[. + 1]; $versions[.]) end]
' $VERSIONS_DIR/*.json > wynnbuilder.json.tmp || abort "Could not merge the WynnBuilder versions"

mv wynnbuilder.json.tmp wynnbuilder.json
rm -rf $REPO_DIR $VERSIONS_DIR

jq '.' < wynnbuilder.json > wynnbuilder_expanded.json

# Abilities that can not be found by their name have to be added to ability_name
jq -r --slurpfile game abilities_v2.json '
    # The first level is named inconsistently, which Wynntils already handles
    def base_name: sub(" [I1]$"; "");

    last.abilities | to_entries[]
    | .key as $class
    | [$game[0][$class].nodes[].name | base_name] as $names
    | .value[].name
    | select(base_name | IN($names[]) | not)
    | "Warning: Unknown \($class) ability in WynnBuilder: \(.)"
' wynnbuilder.json

MD5=$(md5sum $TARGET_DIR/wynnbuilder.json | cut -d' ' -f1)
jq '. = [.[] | if (.id == "dataStaticWynnbuilder") then (.md5 = "'$MD5'") else . end]' < ../Data-Storage/urls.json > ../Data-Storage/urls.json.tmp
mv ../Data-Storage/urls.json.tmp ../Data-Storage/urls.json
