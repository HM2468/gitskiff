module  Gitskiff
  class GitskiffFlow
    NORMAL = ProtectedBranch::PB_TYPE_ALL # 0
    PROTECT = ProtectedBranch::PB_TYPE_PROTECTED # 1
    READONLY = ProtectedBranch::PB_TYPE_READONLY # 2

    BRANCH_MODEL = {
      single_branch_model: '1',
      prod_dev_model: '2',
      prod_dev_feat_model: '3',
      prod_dev_feat_rel_model: '4',
      prod_dev_feat_rel_bugfix_model: '5',
      custom_model: '6'
    }

    BRANCH_MODEL_NAME_MAPS = {
      '1' => 'Single branch model',
      '2' => 'Production/development model',
      '3' => 'Feature/Release Model',
      '4' => 'Development/publishing separation model',
      '5' => 'Development/deployment/bug separation model',
      '6' => 'git-flow [customizable]'
    }

    BRANCH_TYPE_NAMES = {
      prod:   'Production environment branch',
      dev:    'Development branch',
      feat:   'Feature branch',
      rel:    'Release branch',
      bugfix: 'Patch branch',
      tag:    'Version tag branch'
    }.freeze

    BRANCH_MODEL_DISPLAY_NAMES = {
      single_branch_model:          'Single branch model (only create the master branch)',
      prod_dev_model:                'Production/development model (supporting master/develop type branches).',
      prod_dev_feat_model:           'Feature/Release Model (supports master/develop/feature type branches).',
      prod_dev_feat_rel_model:       'Development/publishing separation model (supports master/develop/feature/release type branches)',
      prod_dev_feat_rel_bugfix_model: 'Development/deployment/bug separation model (supports master/develop/feature/release/hotfix type branches)',
      custom_model:                  'git-flow [customizable]'
    }.freeze

    BRANCH_TYPE = %w[prod dev feat rel bugfix tag]

    CUSTOM_MODEL_DEFAULT = {
      prod: 'master',
      dev: 'develop',
      feat: 'feature',
      rel: 'release',
      bugfix: 'hotfix',
      tag: ''
    }

    attr_accessor :single_branch_model, :prod_dev_model,
                  :prod_dev_feat_model, :prod_dev_feat_rel_model,
                  :prod_dev_feat_rel_bugfix_model, :custom_model

    def initialize
      @single_branch_model = generate_single_branch_model
      @prod_dev_model = generate_prod_dev_model
      @prod_dev_feat_model  = generate_prod_dev_feat_model
      @prod_dev_feat_rel_model = generate_prod_dev_feat_rel_model
      @prod_dev_feat_rel_bugfix_model = generate_prod_dev_feat_rel_bugfix_model
      @custom_model = generate_custom_default_branch_model
    end

    def create_or_update_gitskiff_flow_branch(model, repo = nil, branches = {})
      return true if model == BRANCH_MODEL[:single_branch_model]

      regenerate_custom_model(branches) if model == BRANCH_MODEL[:custom_model]

      # repo = Repo.find_with_namespace('updatatogroup2_admin/test-git-tree')
      branches_info = current_model_branches(model)
      branches_info.values.each do |branch|
        repo.create_or_update_gitskiff_flow_branch(branch[:name], branch[:type], 'master')
      end
    end

    def current_model_branches(model)
      send(BRANCH_MODEL.invert[model]) rescue {}
    end

    #
    # branches: {
    #   prod: 'master',
    #   dev: 'develop',
    #   feat: 'feature',
    #   rel: 'release',
    #   bugfix: 'bugfix',
    #   tag: ''
    # }
    #
    def regenerate_custom_model(branches)
      default_model_types = @custom_model.keys  # [:prod, :dev, :feat, :rel, :bugfix, :tag]
      custom_model_types = branches.keys
      default_model_types.each do |model_type|
        @custom_model.delete(model_type) && next if !custom_model_types.include?(model_type.to_s)
        @custom_model[model_type][:name] = branches[model_type.to_s]
      end
    end

    private

    def generate_single_branch_model
      {
        prod: {
          name: 'master',
          type: NORMAL
        }
      }
    end

    def generate_prod_dev_model
      {
        prod: {
          name: 'master',
          type: PROTECT
        },
        dev: {
          name: 'develop',
          type: PROTECT
        }
      }
    end

    def generate_prod_dev_feat_model
      @prod_dev_model.merge({
        feat: {
          name: 'feature',
          type: NORMAL
        }
      })
    end

    def generate_prod_dev_feat_rel_model
      @prod_dev_feat_model.merge({
        rel: {
          name: 'release',
          type: READONLY
        }
      })
    end

    def generate_prod_dev_feat_rel_bugfix_model
      @prod_dev_feat_rel_model.merge({
        bugfix: {
          name: 'hotfix',
          type: NORMAL
        }
      })
    end

    def generate_custom_default_branch_model
      @prod_dev_feat_rel_bugfix_model.merge({
        tag: {
          name: 'tag',
          type: NORMAL
        }
      })
    end
  end
end
