import Foundation
import PaseoProtocol
import Testing

/// The check-details payloads the forge RPCs return, keyed to
/// `packages/protocol/src/messages.ts` (`CheckoutCheckDetailsSchema`, `CheckoutPipelineSchema`).
@Suite struct CheckoutDetailsWireTests {
    private let decoder = JSONDecoder()

    @Test func decodesGitHubCheckDetailsAndAppliesDefaults() throws {
        let json = """
            {"type":"session","message":{"type":"checkout.forge.get_check_details.response","payload":{
              "cwd":"/repo","success":true,
              "details":{
                "checkRunId":12345,
                "name":"server tests",
                "status":"completed",
                "conclusion":"failure",
                "url":"https://github.com/acme/repo/actions/runs/456/job/789",
                "output":{"title":"Tests failed","summary":"1 failure","text":"Assertion failed"},
                "annotations":[{"path":"Sources/index.ts","startLine":10,"endLine":12,
                  "annotationLevel":"failure","message":"Expected true"}],
                "failedJobs":[{"jobId":789,"name":"test","status":"completed",
                  "conclusion":"failure","logTail":"last line","logTruncated":false}]
              },
              "error":null,"requestId":"cd1"}}}
            """
        let payload = try decoder.decode(
            SessionPayloadEnvelope<CheckoutCheckDetailsResponse>.self, from: Data(json.utf8)
        ).payload
        #expect(payload.success)
        let details = try #require(payload.details)
        #expect(details.checkRunId == 12345)
        #expect(details.output?.title == "Tests failed")
        #expect(details.annotations.count == 1)
        #expect(details.annotations[0].startLine == 10)
        #expect(details.annotations[0].endLine == 12)
        #expect(details.failedJobs.first?.logTail == "last line")
        #expect(details.failedJobs.first?.logTruncated == false)
        // Absent arrays and flags take the schema defaults, and GitHub leaves pipeline absent.
        #expect(details.truncated == false)
        #expect(details.pipeline == nil)
    }

    @Test func decodesGitLabPipelineAndJobDefaults() throws {
        let json = """
            {"type":"session","message":{"type":"checkout.forge.get_check_details.response","payload":{
              "cwd":"/repo","success":true,
              "details":{
                "checkRunId":306,
                "name":"Pipeline (feat/x)",
                "annotations":[],
                "failedJobs":[],
                "truncated":false,
                "pipeline":{
                  "id":306,"status":"running","url":"https://gitlab.example.com/g/r/-/pipelines/306",
                  "ref":"feat/x","stages":[
                    {"name":"test","status":"running","jobs":[
                      {"id":929,"name":"unit","stage":"test","status":"running"}
                    ]}
                  ]
                }
              },
              "error":null,"requestId":"cd2"}}}
            """
        let payload = try decoder.decode(
            SessionPayloadEnvelope<CheckoutCheckDetailsResponse>.self, from: Data(json.utf8)
        ).payload
        let pipeline = try #require(payload.details?.pipeline)
        #expect(pipeline.id == 306)
        #expect(pipeline.rawStatus == nil)
        #expect(pipeline.stages.count == 1)
        let job = try #require(pipeline.stages.first?.jobs.first)
        #expect(job.id == 929)
        // Both are schema defaults.
        #expect(job.allowFailure == false)
        #expect(job.durationSeconds == nil)
    }

    @Test func decodesTheDaemonsFailureMessage() throws {
        let json = """
            {"type":"session","message":{"type":"checkout.github.get_check_details.response","payload":{
              "cwd":"/repo","success":false,"details":null,
              "error":{"code":"UNKNOWN","message":"GitHub getCheckDetails requires checkRunId"},
              "requestId":"cd3"}}}
            """
        let payload = try decoder.decode(
            SessionPayloadEnvelope<CheckoutCheckDetailsResponse>.self, from: Data(json.utf8)
        ).payload
        #expect(payload.success == false)
        #expect(payload.details == nil)
        #expect(payload.error?.message == "GitHub getCheckDetails requires checkRunId")
    }
}
