import Foundation

// One check's detail: output, annotations, failed job log tails and (on GitLab) the pipeline
// tree. The daemon fetches this through the forge it resolved for the workspace.
//
// Source: messages.ts `CheckoutForgeGetCheckDetailsRequestSchema`,
// `CheckoutGithubGetCheckDetailsRequestSchema` (COMPAT(githubCheckDetailsRpc), remove after
// 2027-01-17), `CheckoutForgeGetCheckDetailsResponseSchema`,
// `CheckoutGithubGetCheckDetailsResponseSchema` (same payload), `CheckoutCheckDetailsSchema`,
// `CheckoutGithubCheckAnnotationSchema`, `CheckoutGithubCheckJobSchema`,
// `CheckoutPipelineSchema`, `CheckoutPipelineStageSchema`, `CheckoutPipelineJobSchema`.
//
// Gate: `features.forgeCheckDetails` for the neutral RPC; the legacy GitHub twin is used only
// when the host advertises `features.githubCheckDetails` and the PR is on GitHub.
//
// Statuses stay open strings: a daemon may carry values from a newer forge.
// Upstream: packages/app/src/git/pull-request-panel/pane.tsx (handleAddCheckLogsToChat) and
// packages/app/src/git/pull-request-panel/use-pipeline.ts.

/// `checkout.forge.get_check_details.request`: forge-neutral check details.
public struct CheckoutForgeGetCheckDetailsRequest: PaseoRequest {
    public static let type = "checkout.forge.get_check_details.request"
    public static let responseType = "checkout.forge.get_check_details.response"
    public var requestId = ""
    public var cwd: String
    /// GitHub addresses check runs by owner/name. GitLab resolves its project from `cwd` and
    /// omits these.
    public var repoOwner: String?
    public var repoName: String?
    /// A request must address at least one run; the daemon rejects one that addresses none.
    public var checkRunId: Int?
    public var workflowRunId: Int?
    /// GitLab routes check details to the MR's head pipeline. GitHub ignores it.
    public var changeRequestNumber: Int?

    public init(
        cwd: String, repoOwner: String? = nil, repoName: String? = nil,
        checkRunId: Int? = nil, workflowRunId: Int? = nil, changeRequestNumber: Int? = nil
    ) {
        self.cwd = cwd
        self.repoOwner = repoOwner
        self.repoName = repoName
        self.checkRunId = checkRunId
        self.workflowRunId = workflowRunId
        self.changeRequestNumber = changeRequestNumber
    }

    public typealias Response = CheckoutCheckDetailsResponse
}

/// COMPAT(githubCheckDetailsRpc): legacy GitHub-only twin, remove after 2027-01-17.
/// Source: messages.ts `CheckoutGithubGetCheckDetailsRequestSchema`.
public struct CheckoutGithubGetCheckDetailsRequest: PaseoRequest {
    public static let type = "checkout.github.get_check_details.request"
    public static let responseType = "checkout.github.get_check_details.response"
    public var requestId = ""
    public var cwd: String
    public var repoOwner: String?
    public var repoName: String?
    public var checkRunId: Int?
    public var workflowRunId: Int?
    public var changeRequestNumber: Int?

    public init(
        cwd: String, repoOwner: String? = nil, repoName: String? = nil,
        checkRunId: Int? = nil, workflowRunId: Int? = nil, changeRequestNumber: Int? = nil
    ) {
        self.cwd = cwd
        self.repoOwner = repoOwner
        self.repoName = repoName
        self.checkRunId = checkRunId
        self.workflowRunId = workflowRunId
        self.changeRequestNumber = changeRequestNumber
    }

    public typealias Response = CheckoutCheckDetailsResponse
}

/// Shared payload of both check-details responses. `success: false` carries a message in
/// `error`; `details` is nil then.
public struct CheckoutCheckDetailsResponse: Decodable, Sendable {
    public var cwd: String
    public var success: Bool
    public var details: CheckoutCheckDetails?
    public var error: CheckoutError?
    public var requestId: String
}

/// Source: messages.ts `CheckoutCheckDetailsSchema`.
public struct CheckoutCheckDetails: Sendable, Hashable, Decodable {
    public var checkRunId: Int
    public var workflowRunId: Int?
    public var name: String
    public var status: String?
    public var conclusion: String?
    public var url: String?
    public var detailsUrl: String?
    public var output: CheckoutCheckOutput?
    public var annotations: [CheckoutCheckAnnotation]
    public var failedJobs: [CheckoutCheckJob]
    /// The daemon capped annotations, jobs or log tails when it built this payload.
    public var truncated: Bool
    /// Present on GitLab; absent for GitHub/Gitea.
    public var pipeline: CheckoutPipeline?

    private enum K: String, CodingKey {
        case checkRunId, workflowRunId, name, status, conclusion, url, detailsUrl, output
        case annotations, failedJobs, truncated, pipeline
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        checkRunId = try c.decode(Int.self, forKey: .checkRunId)
        workflowRunId = try c.decodeIfPresent(Int.self, forKey: .workflowRunId)
        name = try c.decode(String.self, forKey: .name)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        conclusion = try c.decodeIfPresent(String.self, forKey: .conclusion)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        detailsUrl = try c.decodeIfPresent(String.self, forKey: .detailsUrl)
        output = try c.decodeIfPresent(CheckoutCheckOutput.self, forKey: .output)
        annotations =
            try c.decodeIfPresent([CheckoutCheckAnnotation].self, forKey: .annotations) ?? []
        failedJobs = try c.decodeIfPresent([CheckoutCheckJob].self, forKey: .failedJobs) ?? []
        truncated = try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
        pipeline = try c.decodeIfPresent(CheckoutPipeline.self, forKey: .pipeline)
    }
}

/// The check run's output block (`output` in `CheckoutCheckDetailsSchema`).
public struct CheckoutCheckOutput: Sendable, Hashable, Decodable {
    public var title: String?
    public var summary: String?
    public var text: String?
}

/// An inline annotation. Source: messages.ts `CheckoutGithubCheckAnnotationSchema`.
public struct CheckoutCheckAnnotation: Sendable, Hashable, Decodable {
    public var path: String?
    public var startLine: Int?
    public var endLine: Int?
    public var annotationLevel: String?
    public var message: String?
    public var title: String?
    public var rawDetails: String?
}

/// One failed job and the tail of its log. Source: messages.ts `CheckoutGithubCheckJobSchema`.
public struct CheckoutCheckJob: Sendable, Hashable, Decodable {
    public var jobId: Int
    public var name: String
    public var status: String?
    public var conclusion: String?
    public var url: String?
    public var logTail: String?
    public var logTruncated: Bool?
}

/// Source: messages.ts `CheckoutPipelineSchema`.
public struct CheckoutPipeline: Sendable, Hashable, Decodable {
    public var id: Int
    public var status: String
    public var rawStatus: String?
    public var url: String?
    public var ref: String?
    public var sha: String?
    public var stages: [CheckoutPipelineStage]

    private enum K: String, CodingKey { case id, status, rawStatus, url, ref, sha, stages }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = try c.decode(Int.self, forKey: .id)
        status = try c.decode(String.self, forKey: .status)
        rawStatus = try c.decodeIfPresent(String.self, forKey: .rawStatus)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        ref = try c.decodeIfPresent(String.self, forKey: .ref)
        sha = try c.decodeIfPresent(String.self, forKey: .sha)
        stages = try c.decodeIfPresent([CheckoutPipelineStage].self, forKey: .stages) ?? []
    }
}

/// Source: messages.ts `CheckoutPipelineStageSchema`.
public struct CheckoutPipelineStage: Sendable, Hashable, Decodable {
    public var name: String
    public var status: String
    public var jobs: [CheckoutPipelineJob]

    private enum K: String, CodingKey { case name, status, jobs }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        name = try c.decode(String.self, forKey: .name)
        status = try c.decode(String.self, forKey: .status)
        jobs = try c.decodeIfPresent([CheckoutPipelineJob].self, forKey: .jobs) ?? []
    }
}

/// Source: messages.ts `CheckoutPipelineJobSchema`.
public struct CheckoutPipelineJob: Sendable, Hashable, Decodable {
    public var id: Int
    public var name: String
    public var stage: String
    public var status: String
    public var rawStatus: String?
    public var url: String?
    public var allowFailure: Bool
    public var durationSeconds: Double?

    private enum K: String, CodingKey {
        case id, name, stage, status, rawStatus, url, allowFailure, durationSeconds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        stage = try c.decode(String.self, forKey: .stage)
        status = try c.decode(String.self, forKey: .status)
        rawStatus = try c.decodeIfPresent(String.self, forKey: .rawStatus)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        allowFailure = try c.decodeIfPresent(Bool.self, forKey: .allowFailure) ?? false
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
    }
}
