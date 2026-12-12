import 'package:workaxis/core/backend/data_gateway.dart';
import 'package:workaxis/core/backend/json_reader.dart';
import 'package:workaxis/features/access/data/access_remote_data_source.dart';
import 'package:workaxis/features/access/domain/models/access_member_record.dart';
import 'package:workaxis/features/access/domain/models/branch_summary.dart';
import 'package:workaxis/features/access/domain/models/organization_summary.dart';
import 'package:workaxis/features/authentication/domain/models/account_status.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';

/// [AccessRemoteDataSource] backed by the data gateway
/// (`GetMyMember`, `ListMyBranchAssignments`, `ListBranchesByOrg`).
class SqlConnectAccessRemoteDataSource
    implements AccessRemoteDataSource, CombinedAccessRemoteDataSource {
  SqlConnectAccessRemoteDataSource({required this._gateway});

  final DataGateway _gateway;

  @override
  Future<AccessMemberRecord?> fetchMyMember() async {
    final data = await _gateway.call('GetMyMember');
    return _member(data);
  }

  @override
  Future<({AccessMemberRecord? member, List<BranchSummary> branches})>
  fetchMyAccess() async {
    final data = await _gateway.call('GetMyAccess');
    final member = _member(data.object('memberData'));
    final branches = data.optObject('branchData');
    if (member == null || branches == null) {
      return (member: member, branches: const <BranchSummary>[]);
    }
    final organization = member.organization;
    final assigned = member.role == UserRole.orgAdmin && organization != null
        ? [
            for (final branch
                in branches.optObjects('branches') ??
                    const <Map<String, dynamic>>[])
              _summary(branch, organizationId: organization.id),
          ]
        : [
            for (final assignment
                in branches.optObjects('userBranchAssignments') ??
                    const <Map<String, dynamic>>[])
              _summary(assignment.object('branch')),
          ];
    return (member: member, branches: assigned);
  }

  AccessMemberRecord? _member(Map<String, dynamic> data) {
    final member = data.objects('organizationMembers').firstOrNull;
    if (member == null) return null;
    final org = member.optObject('organization');
    final role = member.string('role');
    final status = member.string('status');
    return AccessMemberRecord(
      memberId: member.string('id'),
      authUid: member.optString('authUid'),
      role: UserRole.values.where((r) => r.name == role).firstOrNull,
      status: AccountStatus.values.where((s) => s.name == status).firstOrNull,
      organization: org == null
          ? null
          : OrganizationSummary(
              id: org.string('id'),
              name: org.string('name'),
              code: org.string('code'),
              logoUrl: org.optString('logoUrl'),
              contactEmail: org.optString('contactEmail'),
              contactPhone: org.optString('contactPhone'),
              isActive: org.string('status') == 'active',
            ),
    );
  }

  @override
  Future<List<BranchSummary>> fetchMyAssignedBranches() async {
    final data = await _gateway.call('ListMyBranchAssignments');
    return _assignedBranches(data);
  }

  List<BranchSummary> _assignedBranches(Map<String, dynamic> data) => [
    for (final assignment in data.objects('userBranchAssignments'))
      _summary(assignment.object('branch')),
  ];

  @override
  Future<List<BranchSummary>> fetchOrganizationBranches(
    String organizationId,
  ) async {
    final data = await _gateway.call('ListBranchesByOrg', {
      'orgId': organizationId,
    });
    return [
      for (final branch in data.objects('branches'))
        _summary(branch, organizationId: organizationId),
    ];
  }

  BranchSummary _summary(Map<String, dynamic> b, {String? organizationId}) {
    return BranchSummary(
      id: b.string('id'),
      organizationId: organizationId ?? b.object('organization').string('id'),
      name: b.string('name'),
      code: b.string('code'),
      location: b.optString('location') ?? '',
      latitude: b.optNumber('latitude'),
      longitude: b.optNumber('longitude'),
      geofenceRadiusMeters: b.optInt('geofenceRadiusMeters'),
      isActive: b.string('status') == 'active',
    );
  }
}
