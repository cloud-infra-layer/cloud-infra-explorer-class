require "test_helper"

class NavigationTest < ActionDispatch::IntegrationTest
  test "shared navigation works across overview and inventory" do
    env_id = environments(:course_development).id
    pages = {
      root_path => "Overview",
      home_index_path => "Overview",
      resources_path => "Inventory",
      resources_path(category: "compute") => "Inventory",
      environments_path => "Cloud Accounts"
    }

    pages.each do |path, active_label|
      get path

      assert_response :success
      assert_select "html[lang=en]"
      assert_select "header a[href=?]", root_path, text: "Cloud Infrastructure Explorer"
      assert_select "a.skip-link[href='#main-content']"
      assert_select "main#main-content", count: 1
      assert_select "nav[aria-label='Primary navigation']" do
        assert_select "a[href=?]", root_path(environment_id: env_id), text: "Overview"
        assert_select "a[href=?]", resources_path(environment_id: env_id), text: "Inventory"
        assert_select "a[href=?]", environments_path, text: "Cloud Accounts"
        assert_select "a[aria-current=page]", count: 1, text: active_label
      end
    end
  end

  test "navigation routes resolve to their intended controllers" do
    assert_routing "/", controller: "dashboard", action: "index"
    assert_recognizes({ controller: "home", action: "index" }, "/home/index")
    assert_routing "/resources", controller: "resources", action: "index"
  end
end
