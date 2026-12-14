import Foundation

/// Lists Homebrew services and Docker containers, and starts, stops or restarts them.
@MainActor
final class ServicesModel: ObservableObject {
    enum Availability: Equatable { case unknown, available, notInstalled, notRunning }

    @Published private(set) var brew: [BrewService] = []
    @Published private(set) var groups: [ContainerGroup] = []
    @Published private(set) var brewAvailability = Availability.unknown
    @Published private(set) var dockerAvailability = Availability.unknown
    /// Ids of the services, groups and containers an action is running on.
    @Published private(set) var busy: Set<String> = []
    @Published private(set) var isRefreshing = false
    @Published var errorMessage: String?

    private let shell: ShellRunner

    init(shell: ShellRunner) { self.shell = shell }

    var runningCount: Int { brew.filter(\.isRunning).count + groups.reduce(0) { $0 + $1.runningCount } }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        async let services: Void = refreshBrew()
        async let containers: Void = refreshDocker()
        _ = await (services, containers)
    }

    private func refreshBrew() async {
        guard shell.which("brew") != nil else { brewAvailability = .notInstalled; return }
        let result = await shell.run("brew", ["services", "list", "--json"], timeout: 30, quiet: !AppEnvironment.isDeveloperBuild)
        guard result.succeeded else { brewAvailability = .notRunning; brew = []; return }
        let latest = DevServicesParser.brewServices(result.stdout)
        if latest != brew { brew = latest }
        brewAvailability = .available
    }

    private func refreshDocker() async {
        guard shell.which("docker") != nil else { dockerAvailability = .notInstalled; return }
        let result = await shell.run("docker", DevServicesParser.containerArguments, timeout: 15, quiet: true)
        guard result.succeeded else { dockerAvailability = .notRunning; groups = []; return }
        let latest = DevServicesParser.group(DevServicesParser.containers(result.stdout))
        if latest != groups { groups = latest }
        dockerAvailability = .available
    }

    func perform(_ action: ServiceAction, on service: BrewService) async {
        guard !service.needsAdmin else { return }
        await run(id: service.id, name: service.name, action: action,
                  tool: "brew", arguments: ["services", action.rawValue, service.name])
    }

    func perform(_ action: ServiceAction, on group: ContainerGroup) async {
        let ids = DevServicesParser.targets(action, in: group.containers)
        guard !ids.isEmpty else { return }
        await run(id: group.id, name: group.name, action: action, tool: "docker", arguments: [action.rawValue] + ids)
    }

    func perform(_ action: ServiceAction, on container: DevContainer) async {
        await run(id: container.id, name: container.name, action: action,
                  tool: "docker", arguments: [action.rawValue, container.id])
    }

    private func run(id: String, name: String, action: ServiceAction, tool: String, arguments: [String]) async {
        guard !busy.contains(id) else { return }
        busy.insert(id)
        defer { busy.remove(id) }
        errorMessage = nil
        let result = await shell.run(tool, arguments, timeout: 120)
        if !result.succeeded {
            var message = result.failureMessage("\(action.rawValue) \(name)", tool: tool)
            message.detail = "$ \(tool) \(arguments.joined(separator: " "))\n" + (message.detail ?? "")
            errorMessage = message.displayText
        }
        // A refresh already under way may have read the old state, so wait for it and read again.
        while isRefreshing { try? await Task.sleep(nanoseconds: 100_000_000) }
        await refresh()
    }
}
