#!/bin/sh
# This script is used to update the fields needed to read and create custom items in WynnBuilder links.
#
# Links only contain the position of a field in this list, and the position of a value for enums.
# Stats use their api name instead of the one from WynnBuilder.

TARGET_DIR=$(cd $(dirname "$0")/.. >/dev/null 2>&1 && pwd)/Reference

cd $TARGET_DIR

REPO_URL=https://raw.githubusercontent.com/wynnbuilder/wynnbuilder.github.io/HEAD

abort() {
    rm -f custom.js.tmp build_utils.js.tmp translate_mappings.json.tmp wynnbuilder_custom_item_fields.json.tmp
    echo "Error: $1, aborting"
    exit 1
}

# Converts an array of strings in a JavaScript file to JSON
read_array() {
    sed -e 's|/\*[^*]*\*/||g' -e 's|//.*||' "$1" \
        | tr -d '\r\n' \
        | grep -oE "(let|const) $2 *= *\[[^]]*\]" \
        | grep -oE "[\"'][^\"']+[\"']" \
        | tr "'" '"' \
        | jq -c -s 'if length == 0 then error("Missing array") else . end' \
        || abort "Could not find $2 in the WynnBuilder files" >&2
}

curl -sfL -o custom.js.tmp "$REPO_URL/js/custom.js" \
    && curl -sfL -o build_utils.js.tmp "$REPO_URL/js/build_utils.js" \
    && curl -sfL -o translate_mappings.json.tmp "$REPO_URL/py_script/translate_mappings.json" \
    || abort "Could not download the WynnBuilder files"

FIELDS=$(read_array custom.js.tmp ci_save_order) || exit 1
TEXTS=$(read_array custom.js.tmp non_rolled_strings) || exit 1
RANGES=$(read_array build_utils.js.tmp rolledIDs) || exit 1
TIERS=$(read_array build_utils.js.tmp tiers) || exit 1
ATTACK_SPEEDS=$(read_array build_utils.js.tmp attackSpeeds) || exit 1
CLASSES=$(read_array build_utils.js.tmp classes) || exit 1
ARMOR=$(read_array build_utils.js.tmp armorTypes) || exit 1
ACCESSORIES=$(read_array build_utils.js.tmp accessoryTypes) || exit 1
WEAPONS=$(read_array build_utils.js.tmp weaponTypes) || exit 1
CONSUMABLES=$(read_array build_utils.js.tmp consumableTypes) || exit 1
TOMES=$(read_array build_utils.js.tmp tome_types) || exit 1

# "xpBonus" is the old name of "combatExperience", and both are mapped to the same field
jq -b -n \
    --argjson fields "$FIELDS" \
    --argjson texts "$TEXTS" \
    --argjson ranges "$RANGES" \
    --argjson tiers "$TIERS" \
    --argjson attack_speeds "$ATTACK_SPEEDS" \
    --argjson classes "$CLASSES" \
    --argjson types "[$ARMOR, $ACCESSORIES, $WEAPONS, $CONSUMABLES, $TOMES]" \
    --slurpfile mappings translate_mappings.json.tmp '
    ($mappings[0].identifications | del(.xpBonus) | with_entries({ key: .value, value: .key })) as $api_names
    | { tier: $tiers, type: ($types | add), atkSpd: $attack_speeds, classReq: $classes } as $enums
    | $fields | map(
        . as $field
        | { name: ($api_names[$field] // $field) }
        + if $enums | has($field) then { type: "enum", values: $enums[$field] }
        elif $texts | index($field) then { type: "text" }
        elif $ranges | index($field) then { type: "range" }
        else { type: "number" }
        end
    )
' > wynnbuilder_custom_item_fields.json.tmp || abort "Could not convert the WynnBuilder custom item fields"

mv wynnbuilder_custom_item_fields.json.tmp wynnbuilder_custom_item_fields.json
rm custom.js.tmp build_utils.js.tmp translate_mappings.json.tmp

MD5=$(md5sum $TARGET_DIR/wynnbuilder_custom_item_fields.json | cut -d' ' -f1)
jq '. = [.[] | if (.id == "dataStaticWynnbuilderCustomItemFields") then (.md5 = "'$MD5'") else . end]' < ../Data-Storage/urls.json > ../Data-Storage/urls.json.tmp
mv ../Data-Storage/urls.json.tmp ../Data-Storage/urls.json
