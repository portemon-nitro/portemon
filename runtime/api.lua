---@meta

---@class PortemonRuntimeInfo
---@field protocol 1
---@field inputDigest string
---@field assetContractSourceDigest string
---@field loveCommit string
---@field target string

---@class PortemonRuntimeAssetContract
---@field revision integer
---@field scriptApi integer
---@field sourceDigest string
---@field definitions table

---@class PortemonRuntimeFamily
---@field name string
---@field operation string
---@field sources table
---@field parameters table
---@field outputs table
---@field size 'normal'|'heavy'|'jumbo'

---@class PortemonRuntimeProfile
---@field versionId string
---@field romSha1 string
---@field luaDigest string
---@field assetContract PortemonRuntimeAssetContract
---@field families PortemonRuntimeFamily[]

---@class PortemonRuntimeManagedBinding
---@field kind 'managed_archive'
---@field relativePath string
---@field romSha1 string
---@field zipEntry string

---@class PortemonRuntimeExternalBinding
---@field kind 'external_path'
---@field path string
---@field zipEntry false|string

---@alias PortemonRuntimeBinding PortemonRuntimeManagedBinding|PortemonRuntimeExternalBinding

---@class PortemonRuntimeJobRef
---@field family string
---@field selector table<string, string|number|boolean|table>

---@class PortemonRuntimeRestore
---@field omit PortemonRuntimeJobRef[]

---@class PortemonRuntimeRequestJob
---@field family string
---@field selector table<string, string|number|boolean|table>
---@field depends PortemonRuntimeJobRef[]
---@field finalize table|nil

---@class PortemonRuntimeRequestPlan
---@field roots PortemonRuntimeJobRef[]
---@field jobs PortemonRuntimeRequestJob[]

---@class PortemonRuntimeProducer
local producer = {}

---@param profile PortemonRuntimeProfile
---@param binding PortemonRuntimeBinding|nil
---@param mode 'interactive'|'batch'
---@param restore PortemonRuntimeRestore|nil
---@return PortemonRuntimeSession session
function producer:select(profile, binding, mode, restore) end

function producer:shutdown() end

---@param input table<string, unknown> source intake request
---@param catalog table<string, unknown> version catalog records
---@param expectedVersionId string|nil required version when the intake must match one
---@return PortemonRuntimeSourceTicket ticket
function producer:beginSource(input, catalog, expectedVersionId) end

---@param ticket PortemonRuntimeSourceTicket live source ticket
---@param barrier userdata|nil caller barrier scoping the permit
---@return userdata permit opaque import permit consumed by the ticket commit
function producer:sourcePermit(ticket, barrier) end

---@param verified userdata verified native source handle
---@param query table<string, unknown> bounded inspection query
---@return PortemonRuntimeInspectionTicket ticket
function producer:inspectSource(verified, query) end

---@class PortemonRuntimeSourceDescriptor
---@field versionId string
---@field romSha1 string
---@field kind string
---@field path string|false
---@field displayName string
---@field zipEntry string|false
---@field size integer

---@class PortemonRuntimeSourceStatus
---@field state string
---@field stage string
---@field sourceName string
---@field progress number
---@field canCancel boolean
---@field iconAvailable boolean
---@field error PortemonRuntimeError|nil
---@field diagnostic PortemonRuntimeError|nil
---@field versionId string|nil
---@field descriptor PortemonRuntimeSourceDescriptor|nil

---@class PortemonRuntimeInspectionStatus
---@field state string
---@field error PortemonRuntimeError|nil

---@class PortemonRuntimeSourceTicket
local sourceTicket = {}

---@return PortemonRuntimeSourceStatus status
function sourceTicket:status() end

function sourceTicket:cancel() end

---@param paths table<string, unknown> managed stage paths
---@return boolean staged
function sourceTicket:stageManaged(paths) end

---@param permit userdata import permit from the producer
---@return boolean committed
function sourceTicket:commit(permit) end

---@return { source: userdata, descriptor: PortemonRuntimeSourceDescriptor } taken
function sourceTicket:takeSource() end

---@return love.Data? png
---@return PortemonRuntimeError? diagnostic
function sourceTicket:takeIcon() end

---@class PortemonRuntimeInspectionTicket
local inspectionTicket = {}

---@return PortemonRuntimeInspectionStatus status
function inspectionTicket:status() end

---@return boolean cancelled
function inspectionTicket:cancel() end

---@return table<string, unknown> result detached inspection result
function inspectionTicket:take() end

---@class PortemonRuntimeIdentity
---@field schema 3
---@field versionId string
---@field romSha1 string
---@field assetRevision string
---@field scriptApi string
---@field producerId string
---@field generationId string

---@class PortemonRuntimeError
---@field code string
---@field message string

---@class PortemonRuntimeScopeRoots
---@field name string
---@field roots PortemonRuntimeJobRef[]

---@class PortemonRuntimeScopes
---@field milestones PortemonRuntimeScopeRoots[]
---@field complete PortemonRuntimeJobRef[]

---@class PortemonRuntimeSessionStatus
---@field state 'selecting'|'active'|'retired'|'failed'|'closed'
---@field identity PortemonRuntimeIdentity
---@field source {state:'unchecked'|'checking'|'ready'|'not_needed'|'failed', error?:PortemonRuntimeError}
---@field scopes {sealed:boolean,milestones:table,complete:table}
---@field firstPlayRecorded string|nil
---@field error PortemonRuntimeError|nil

---@class PortemonRuntimeObservation
---@field state 'pending'|'ready'|'failed'|'cancelled'
---@field error PortemonRuntimeError|nil

---@class PortemonRuntimeLookup
---@field state 'absent'|'ready'
---@field fact {depends: PortemonRuntimeJobRef[], paths: string[]}|nil
---@field metadata table|nil

---@class PortemonRuntimeSourceOffer
---@field state 'accepted'|'unused'|'rejected'
---@field error PortemonRuntimeError|nil

---@class PortemonRuntimeBarrierStatus
---@field state 'pending'|'ready'|'failed'
---@field error PortemonRuntimeError|nil

---@class PortemonRuntimeSnapshotStatus
---@field state 'clean'|'dirty'|'writing'|'failed'|'closed'
---@field revision integer
---@field durableRevision integer|nil
---@field writingRevision integer|nil
---@field error PortemonRuntimeError|nil

---@class PortemonRuntimeStatistics
---@field sourceBytes integer
---@field indexBytes integer
---@field residentPackedBytes integer
---@field preparedBytes integer
---@field activeLogicalBytes integer
---@field snapshotExtraBytes integer
---@field queuedJobs integer
---@field runningJobs integer
---@field preparedJobs integer
---@field committedJobs integer
---@field workerCount integer

---@class PortemonRuntimeSession
local session = {}

---@return PortemonRuntimeSessionStatus status
function session:status() end

---@param plan PortemonRuntimeRequestPlan
---@param urgency 'required'|'near'|'sweep'
---@return userdata ticket
function session:request(plan, urgency) end

---@param ticket userdata
---@return PortemonRuntimeObservation observation
function session:observe(ticket) end

---@param jobRef PortemonRuntimeJobRef
---@return boolean committed
function session:committed(jobRef) end

---@param jobRef PortemonRuntimeJobRef
---@return PortemonRuntimeLookup result
function session:lookup(jobRef) end

--- Names the value at `path` (string or integer keys, empty for the whole
--- result) inside the projected result of a dependency job. Usable anywhere
--- inside a finalize record value; resolved when the bundle is emitted.
---@param jobRef PortemonRuntimeJobRef
---@param path (string|integer)[]
---@return userdata leaf
function session:leaf(jobRef, path) end

--- Converts a Lua value (which may hold leaf references and other prebuilt
--- literals) once, for reuse inside finalize record values. Returns nil, not
--- an error, when the value has more than `maxNodes` nodes.
---@param value any
---@param maxNodes integer
---@return userdata|nil literal
function session:literal(value, maxNodes) end

---@return PortemonRuntimeStore|nil store
function session:store() end

---@param scopes PortemonRuntimeScopes
function session:sealScopes(scopes) end

---@param verifiedHandle userdata
---@return PortemonRuntimeSourceOffer result
function session:offerSource(verifiedHandle) end

---@return table sourceStatus
function session:checkBootSource() end

---@param loading boolean
function session:setLoading(loading) end

---@param scopeName string
function session:recordFirstPlay(scopeName) end

---@return userdata barrier
function session:retire() end

---@return userdata barrier
function session:quiesce() end

---@param barrier userdata
---@return PortemonRuntimeBarrierStatus status
function session:barrierStatus(barrier) end

---@return PortemonRuntimeSnapshotStatus status
function session:snapshotStatus() end

---@return PortemonRuntimeStatistics statistics
function session:statistics() end

---@return integer targetRevision
function session:flush() end

---@class PortemonRuntimeData : love.Data
local runtimeData = {}

---@return PortemonRuntimeData logical native logical bytes; STORE returns the receiver
function runtimeData:materialize() end

---@class PortemonRuntimeStoreReference
---@field sourceId string
---@field contentId string
---@field path string
---@field size integer
---@field method 0|8
---@field body love.Data
---@field unsignedCrc32 integer

---@class PortemonRuntimeStore
local store = {}

---@return string versionId
function store:versionId() end

---@return string sourceId
function store:sourceId() end

---@param path string
---@return PortemonRuntimeStoreReference|nil reference
function store:resolveAsset(path) end

---@param prefix string
---@return string[] paths
function store:paths(prefix) end

---@param path string
---@return string[] items
function store:getDirectoryItems(path) end

---@param path string
---@param expectedType string
---@return boolean exists
function store:exists(path, expectedType) end

---@param path string
---@return table|nil info
function store:getInfo(path) end

function store:close() end

---@class PortemonRuntime
local runtime = {}

---@return PortemonRuntimeInfo info
function runtime.info() end

---@return PortemonRuntimeProducer producer
function runtime.newProducer() end

return runtime
