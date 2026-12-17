import { LightningElement, track } from 'lwc';
import getMyAccess from '@salesforce/apex/DealerPortalMyAccessController.getMyAccess';
import setFeatureAccess from '@salesforce/apex/DealerPortalMyAccessController.setFeatureAccess';
import getDealerTeam from '@salesforce/apex/DealerPortalMyAccessController.getDealerTeam';
import setTeamMemberRole from '@salesforce/apex/DealerPortalMyAccessController.setTeamMemberRole';
import setTeamMemberFeature from '@salesforce/apex/DealerPortalMyAccessController.setTeamMemberFeature';

export default class DealerPortalMyAccess extends LightningElement {
    @track data;
    @track isLoading = true;
    @track error;
    @track toggleError;
    @track savingKeys = {};

    @track teamData;
    @track teamLoading = false;
    @track teamError;
    @track teamSaving = {};

    async loadTeam() {
        this.teamLoading = true;
        this.teamError = null;
        try {
            this.teamData = await getDealerTeam();
        } catch (err) {
            this.teamError = this.extractError(err);
            this.teamData = undefined;
        } finally {
            this.teamLoading = false;
        }
    }

    async handleTeamToggle(event) {
        const contactId = event.target.dataset.contact;
        const kind = event.target.dataset.kind;
        const enabled = event.target.checked === true;
        if (!contactId || this.teamSaving[contactId] === true) {
            return;
        }
        this.teamError = null;
        this.teamSaving = Object.assign({}, this.teamSaving, { [contactId]: true });
        try {
            let result;
            if (kind === 'role') {
                result = await setTeamMemberRole({
                    contactId: contactId,
                    role: event.target.dataset.value,
                    enabled: enabled
                });
            } else {
                result = await setTeamMemberFeature({
                    contactId: contactId,
                    featureKey: event.target.dataset.key,
                    enabled: enabled
                });
            }
            this.teamData = result;
        } catch (err) {
            this.teamError = this.extractError(err);
            await this.refreshTeam();
        } finally {
            const next = Object.assign({}, this.teamSaving);
            delete next[contactId];
            this.teamSaving = next;
        }
    }

    async refreshTeam() {
        try {
            this.teamData = await getDealerTeam();
        } catch (err) {
            // Keep the last known state; the team error is already shown.
        }
    }

    async handleFeatureToggle(event) {
        const key = event.target.dataset.key;
        const enabled = event.target.checked === true;
        if (!key || this.savingKeys[key] === true) {
            return;
        }
        this.toggleError = null;
        this.savingKeys = Object.assign({}, this.savingKeys, { [key]: true });
        try {
            const result = await setFeatureAccess({ featureKey: key, enabled: enabled });
            this.data = result;
        } catch (err) {
            this.toggleError = this.extractError(err);
            await this.refreshAccess();
        } finally {
            const next = Object.assign({}, this.savingKeys);
            delete next[key];
            this.savingKeys = next;
        }
    }

    async refreshAccess() {
        try {
            this.data = await getMyAccess();
        } catch (err) {
            // Keep the last known state; the toggle error is already shown.
        }
    }

    get canEditFeatures() {
        return this.data !== undefined && this.data !== null && this.data.canEditFeatures === true;
    }

    connectedCallback() {
        this.loadAccess();
    }

    async loadAccess() {
        this.isLoading = true;
        this.error = null;
        try {
            const result = await getMyAccess();
            this.data = result;
            if (result && result.canManageTeam === true) {
                await this.loadTeam();
            }
        } catch (err) {
            this.error = this.extractError(err);
        } finally {
            this.isLoading = false;
        }
    }

    extractError(err) {
        if (!err) {
            return 'Unknown error';
        }
        if (Array.isArray(err.body) && err.body.length > 0) {
            return err.body[0].message || err.message || 'Unknown error';
        }
        if (err.body && err.body.message) {
            return err.body.message;
        }
        return err.message || String(err);
    }

    get hasData() {
        return this.data !== undefined && this.data !== null;
    }

    get accessBannerClass() {
        if (this.data && this.data.accessDenied) {
            return 'access-banner denied';
        }
        if (this.data && !this.data.isPortalUser) {
            return 'access-banner neutral';
        }
        return 'access-banner';
    }

    get identityRows() {
        if (!this.data || !this.data.identity) {
            return [];
        }
        const i = this.data.identity;
        return [
            { label: 'User', value: i.name || '—' },
            { label: 'Contact', value: i.contactLinked ? (i.contactName || '—') : 'Not linked' },
            { label: 'Dealer', value: i.dealershipLinked ? (i.dealerName || '—') : 'Not linked' },
            { label: 'Dealer code', value: i.dealerCode || '—' },
            { label: 'Profile', value: i.profileName || '—' },
            { label: 'User type', value: i.userType || '—' },
            { label: 'Email', value: i.email || '—' },
            { label: 'Phone', value: i.phone || '—' },
            { label: 'Title', value: i.title || '—' },
            { label: 'Dealership portal access', value: i.dealershipPortalAccess || '—' }
        ];
    }

    get featureChips() {
        return this.data && this.data.features ? this.data.features : [];
    }

    get hasFeatures() {
        return this.featureChips.length > 0;
    }

    normalize(value) {
        return (value || '').trim().toLowerCase();
    }

    buildWindowText(from, to) {
        if (from && to) {
            return from + ' → ' + to;
        }
        if (from) {
            return 'From ' + from;
        }
        if (to) {
            return 'Until ' + to;
        }
        return '';
    }

    buildCoverageItem(cov, index) {
        return {
            key: 'cov-' + index,
            index: index,
            coverageType: cov.coverageType || 'Coverage',
            locationName: cov.locationName || 'Location not set',
            siteCode: cov.siteCode || '',
            city: cov.city || '',
            province: cov.province || '',
            activeText: cov.isActive ? 'Active' : 'Inactive',
            badgeClass: cov.isActive ? 'cov-badge active' : 'cov-badge inactive',
            windowText: this.buildWindowText(cov.activeFrom, cov.activeTo)
        };
    }

    get locationCoverageRows() {
        const locs = (this.data && this.data.locations) ? this.data.locations : [];
        const covs = (this.data && this.data.coverage) ? this.data.coverage : [];
        const covItems = covs.map((cov, index) => this.buildCoverageItem(cov, index));
        const used = [];

        const rows = locs.map((loc, index) => {
            const locSite = this.normalize(loc.siteCode);
            const locName = this.normalize(loc.name);
            const matched = [];
            covItems.forEach(function (item) {
                if (used.indexOf(item.index) !== -1) {
                    return;
                }
                const covSite = item.siteCode.trim().toLowerCase();
                const covName = item.locationName.trim().toLowerCase();
                let matchedRow = false;
                if (locSite && covSite) {
                    matchedRow = locSite === covSite;
                } else if (locName && covName) {
                    matchedRow = locName === covName;
                }
                if (matchedRow) {
                    used.push(item.index);
                    matched.push(item);
                }
            });
            const summary = [loc.siteCode, loc.city, loc.province]
                .filter(function (v) { return v; })
                .join(' · ');
            const address = [loc.street, loc.postalCode]
                .filter(function (v) { return v; })
                .join(' ');
            return {
                key: 'combo-loc-' + index,
                rowClass: loc.isPrimary ? 'combo-row primary' : 'combo-row',
                name: loc.name || 'Dealer location',
                summary: summary || '—',
                address: address || '',
                status: loc.status || (loc.isActive ? 'Active' : 'Inactive'),
                isPrimary: loc.isPrimary === true,
                isActive: loc.isActive === true,
                isUnmapped: false,
                unmappedNote: '',
                coverage: matched,
                hasCoverage: matched.length > 0
            };
        });

        covItems.forEach(function (item) {
            if (used.indexOf(item.index) !== -1) {
                return;
            }
            const summary = [item.siteCode, item.city, item.province]
                .filter(function (v) { return v; })
                .join(' · ');
            rows.push({
                key: 'combo-cov-' + item.index,
                rowClass: 'combo-row dealer-coverage-row',
                name: item.locationName,
                summary: summary || '—',
                address: '',
                status: '',
                isPrimary: false,
                isActive: true,
                isUnmapped: true,
                unmappedNote: 'Dealer-level coverage — this location is not mapped to you.',
                coverage: [item],
                hasCoverage: true
            });
        });

        return rows;
    }

    get hasLocationCoverageRows() {
        return this.locationCoverageRows.length > 0;
    }

    get checks() {
        if (!this.data || !this.data.checks) {
            return [];
        }
        const canEdit = this.canEditFeatures === true;
        return this.data.checks.map((check) => {
            let badgeClass = 'check-badge granted';
            if (check.bypassed) {
                badgeClass = 'check-badge bypassed';
            } else if (!check.granted) {
                badgeClass = 'check-badge missing';
            }
            const saving = this.savingKeys[check.key] === true;
            const editable = canEdit && check.bypassed !== true;
            return {
                key: check.key,
                label: check.label,
                description: check.description,
                detail: check.detail,
                source: check.source,
                statusLabel: saving ? 'Saving…' : check.statusLabel,
                granted: check.granted === true,
                badgeClass: badgeClass,
                editable: editable,
                saving: saving,
                isDisabled: !editable || saving,
                rowClass: editable ? 'check-row editable' : 'check-row'
            };
        });
    }

    get canManageTeam() {
        return this.data !== undefined && this.data !== null && this.data.canManageTeam === true;
    }

    get hasTeamMembers() {
        return this.teamMembers.length > 0;
    }

    get teamMembers() {
        const dir = this.teamData;
        if (!dir || !dir.members) {
            return [];
        }
        const roleOpts = dir.roleOptions || [];
        const featureOpts = dir.featureOptions || [];
        return dir.members.map((m) => {
            const saving = this.teamSaving[m.contactId] === true;
            const roles = (m.roles || []).map((r) => this.normalize(r));
            const featureKeys = (m.featureKeys || []).map((k) => this.normalize(k));
            const metaParts = [m.title, m.email, m.portalUserName ? 'User: ' + m.portalUserName : '']
                .filter(function (v) { return v; });
            return {
                contactId: m.contactId,
                name: m.name || 'Portal user',
                meta: metaParts.join(' · '),
                saving: saving,
                roleOptions: roleOpts.map((o) => ({
                    id: m.contactId + '-role-' + o.value,
                    value: o.value,
                    label: o.label,
                    checked: roles.indexOf(this.normalize(o.value)) !== -1,
                    disabled: saving
                })),
                featureOptions: featureOpts.map((f) => ({
                    id: m.contactId + '-feat-' + f.key,
                    featureKey: f.key,
                    label: f.label,
                    checked: featureKeys.indexOf(this.normalize(f.key)) !== -1,
                    disabled: saving
                }))
            };
        });
    }

    get scopeClass() {
        if (this.data && this.data.accessDenied) {
            return 'scope-card denied';
        }
        return 'scope-card';
    }

    get scopeNumber() {
        if (!this.data || !this.data.scope) {
            return 0;
        }
        const count = this.data.scope.visibleApplicationCount;
        return count === undefined || count === null ? 0 : count;
    }
}