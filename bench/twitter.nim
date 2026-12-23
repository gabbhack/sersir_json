## The simdjson twitter.json fixture, not the differently rounded Serde copy.
## See docs/performance.md for the pinned download and verification steps.
import std/[cmdline, opt, syncio]
import sersir, sersir_json
import measure

func absent[T](value: Opt[T]): bool = value.isNone

# Full owned schema for this corpus. Preserve explicit nulls; only omit keys
# that can be absent. Reject unknowns so a new field cannot silently disappear.
type
  Metadata {.serde(denyUnknownFields, renameAll(SnakeCase)).} = object
    resultType, isoLanguageCode: string
  Url {.serde(denyUnknownFields, renameAll(SnakeCase)).} = object
    url, expandedUrl, displayUrl: string
    indices: array[2, int]
  Links {.serde(denyUnknownFields).} = object
    urls: seq[Url]
  UserEntities {.serde(denyUnknownFields).} = object
    url {.skipSerializeIf(absent).}: Opt[Links]
    description: Links
  User {.serde(denyUnknownFields, renameAll(SnakeCase)).} = object
    id: uint64
    idStr, name, screenName, location, description: string
    url: Opt[string]
    entities: UserEntities
    protected: bool
    followersCount, friendsCount, listedCount: int
    createdAt: string
    favouritesCount: int
    utcOffset: Opt[int]
    timeZone: Opt[string]
    geoEnabled, verified: bool
    statusesCount: int
    lang: string
    contributorsEnabled, isTranslator, isTranslationEnabled: bool
    profileBackgroundColor, profileBackgroundImageUrl, profileBackgroundImageUrlHttps: string
    profileBackgroundTile: bool
    profileImageUrl, profileImageUrlHttps: string
    profileBannerUrl {.skipSerializeIf(absent).}: Opt[string]
    profileLinkColor, profileSidebarBorderColor, profileSidebarFillColor, profileTextColor: string
    profileUseBackgroundImage, defaultProfile, defaultProfileImage: bool
    following, followRequestSent, notifications: bool
  Hashtag {.serde(denyUnknownFields).} = object
    text: string
    indices: array[2, int]
  Mention {.serde(denyUnknownFields, renameAll(SnakeCase)).} = object
    screenName, name: string
    id: uint64
    idStr: string
    indices: array[2, int]
  Size {.serde(denyUnknownFields).} = object
    w, h: int
    resize: string
  Sizes {.serde(denyUnknownFields).} = object
    medium, small, thumb, large: Size
  Media {.serde(denyUnknownFields, renameAll(SnakeCase)).} = object
    id: uint64
    idStr: string
    indices: array[2, int]
    mediaUrl, mediaUrlHttps, url, displayUrl, expandedUrl: string
    kind {.renamed("type").}: string
    sizes: Sizes
    sourceStatusId {.skipSerializeIf(absent).}: Opt[uint64]
    sourceStatusIdStr {.skipSerializeIf(absent).}: Opt[string]
  Entities {.serde(denyUnknownFields, renameAll(SnakeCase)).} = object
    hashtags: seq[Hashtag]
    symbols: seq[string] # always empty here
    urls: seq[Url]
    userMentions: seq[Mention]
    media {.skipSerializeIf(absent).}: Opt[seq[Media]]
  Status {.serde(denyUnknownFields, renameAll(SnakeCase)).} = ref object
    metadata: Metadata
    createdAt: string
    id: uint64
    idStr, text, source: string
    truncated: bool
    inReplyToStatusId: Opt[uint64]
    inReplyToStatusIdStr: Opt[string]
    inReplyToUserId: Opt[uint64]
    inReplyToUserIdStr, inReplyToScreenName: Opt[string]
    user: User
    geo, coordinates, place, contributors: Opt[string] # always null here
    retweetedStatus {.skipSerializeIf(absent).}: Opt[Status]
    retweetCount, favoriteCount: int
    entities: Entities
    favorited, retweeted: bool
    possiblySensitive {.skipSerializeIf(absent).}: Opt[bool]
    lang: string
  SearchMetadata {.serde(denyUnknownFields, renameAll(SnakeCase)).} = object
    completedIn: float64
    maxId: uint64
    maxIdStr, nextResults, query, refreshUrl: string
    count: int
    sinceId: uint64
    sinceIdStr: string
  Twitter {.serde(denyUnknownFields, renameAll(SnakeCase)).} = object
    statuses: seq[Status]
    searchMetadata: SearchMetadata

  # Same eight leaves as simdjson/benchmark/partial_tweets. Sersir owns the
  # strings and validates skipped values, unlike an on-demand projection.
  PartialUser {.serde(renameAll(SnakeCase)).} = object
    id: uint64
    screenName: string
  PartialTweet {.serde(renameAll(SnakeCase)).} = object
    createdAt: string
    id: uint64
    text: string
    inReplyToStatusId: Opt[uint64]
    user: PartialUser
    retweetCount, favoriteCount: int
  Partial {.serde.} = object
    statuses: seq[PartialTweet]

var
  input {.threadvar.}: string
  compact {.threadvar.}: string
  output {.threadvar.}: string
  data {.threadvar.}: Twitter

func checksum[T](doc: T): int {.untyped.} =
  var sum = 0
  for t in doc.statuses:
    sum += int(t.id mod 1000000) + int(t.user.id mod 1000000)
    sum += int(t.inReplyToStatusId.get(0'u64) mod 1000000)
    sum += t.createdAt.len + t.text.len + t.user.screenName.len + t.retweetCount + t.favoriteCount
  result = sum mod 1000000

template operation(name, body: untyped) {.untyped.} =
  proc name(): int =
    try: result = body
    except SerdeFailure as failure: panic diagnostic(failure).message

operation(readFull, checksum(fromJson(input, Twitter)))
operation(readCompact, checksum(fromJson(compact, Twitter)))
operation(readPartial, checksum(fromJson(input, Partial)))
operation(writeFresh, toJson(data).len)
operation(writeReuse, (toJsonInto(output, data); output.len))

proc run() {.raises: SerdeFailure.} =
  data = fromJson(input, Twitter)
  compact = toJson(data)
  if input.len != 631515 or compact.len != 466906 or
      data.statuses.len != 100 or data.searchMetadata.count != 100 or
      data.statuses[0].id != 505874924095815681'u64 or checksum(data) != 153625 or
      readPartial() != checksum(data) or toJson(fromJson(compact, Twitter)) != compact or
      writeReuse() != compact.len or output != compact:
    panic "unexpected Twitter fixture or round-trip"
  echo "twitter input=", input.len, " compact=", compact.len, " bytes"
  measure("twitter/full", 16, readFull)
  measure("twitter/compact", 16, readCompact)
  measure("twitter/partial", 16, readPartial)
  measure("twitter/write", 32, writeFresh)
  measure("twitter/reuse", 32, writeReuse, noAlloc = true)

if paramCount() < 1 or paramCount() > 2: panic "usage: twitter INPUT.json [OUTPUT.json]"
try:
  input = readFile(paramStr(1))
  run()
  if paramCount() == 2: writeFile(paramStr(2), output)
except SerdeFailure as failure:
  let e = diagnostic(failure)
  panic e.path & ": " & e.message
except ErrorCode: panic "cannot read or write Twitter fixture"
